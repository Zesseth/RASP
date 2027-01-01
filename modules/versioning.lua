--[[
  RASP Versioning Module
  
  Handles project versioning logic:
  - Parse current version from project name/path
  - Generate new version number
  - Create versioned copy of project with all media
]]--

local versioning = {}

-- Load dependencies (will be available after require in main script)
local config = require("config")
local file_ops = require("file_operations")

-- Get current project information
function versioning.get_project_info()
  -- Get current project
  local proj, proj_path = reaper.EnumProjects(-1)
  
  if not proj_path or proj_path == "" then
    return nil, "No project loaded"
  end
  
  proj_path = file_ops.normalize_path(proj_path)
  
  local proj_dir = file_ops.get_directory(proj_path)
  local proj_filename = file_ops.get_filename(proj_path)
  local proj_basename = file_ops.get_basename(proj_path)
  local proj_ext = file_ops.get_extension(proj_path)
  
  -- Parse version from project name
  local current_version = config.parse_version(proj_basename)
  
  -- Get base name without version suffix
  local base_name = proj_basename
  if current_version then
    base_name = config.strip_version_suffix(proj_basename) or proj_basename
  end
  
  -- Get parent directory (where versioned folders are created)
  local parent_dir = file_ops.get_directory(proj_dir)
  
  -- If parent_dir is nil (project at root level or no parent available),
  -- use proj_dir itself to create versions in the same directory as the project file
  if not parent_dir or parent_dir == "" then
    parent_dir = proj_dir
  end
  
  return {
    project = proj,
    full_path = proj_path,
    directory = proj_dir,
    parent_directory = parent_dir,
    filename = proj_filename,
    basename = proj_basename,
    base_name = base_name,
    extension = proj_ext,
    current_version = current_version,
  }
end

-- Enumerate ALL open projects (every REAPER tab). Handles both EnumProjects
-- binding shapes ((proj, path) and (retval, proj, path)). Enumerates until
-- EnumProjects reports no project: an arbitrary index bound would leave
-- projects in later tabs outside the archiving protections (review, PR #21).
function versioning.get_open_projects()
  local projects = {}
  local idx = 0
  while true do
    local first, second, third = reaper.EnumProjects(idx)
    local proj, proj_path = first, second
    if third ~= nil then
      proj, proj_path = second, third
    end
    if not proj or proj == false then
      break
    end
    if type(proj_path) == "string" and proj_path ~= "" then
      local norm = file_ops.normalize_path(proj_path)
      table.insert(projects, {
        path = norm,
        dir = file_ops.get_directory(norm),
      })
    end
    idx = idx + 1
  end
  return projects
end

-- Get canonical directories of ALL open projects (every REAPER tab), so
-- archiving cannot delete a project that is open in another tab
-- (review, PR #21).
function versioning.get_open_project_dirs()
  local dirs = {}
  for _, p in ipairs(versioning.get_open_projects()) do
    if p.dir then
      dirs[file_ops.canonical_path(p.dir)] = true
    end
  end
  return dirs
end

-- Find highest existing version in parent directory
function versioning.find_highest_version(parent_dir, base_name)
  -- Return 0 if parent_dir is invalid (no existing versions can be found)
  if not parent_dir then return 0 end
  
  local highest = 0
  
  local i = 0
  while true do
    local subdir = reaper.EnumerateSubdirectories(parent_dir, i)
    if not subdir then break end
    
    -- Directory must be exactly base name + version suffix
    -- (a prefix match would count e.g. MyProjectExtra_v005 as a MyProject version)
    if subdir:sub(1, #base_name) == base_name then
      if config.strip_version_suffix(subdir) == base_name then
        local version = config.parse_version(subdir)
        if version and version > highest then
          highest = version
        end
      end
    end
    
    i = i + 1
  end
  
  return highest
end

-- Generate next version number
function versioning.get_next_version(info)
  if info.current_version then
    -- Project already has version, increment it
    return info.current_version + 1
  else
    -- New project, find highest existing version or start fresh
    local highest = versioning.find_highest_version(info.parent_directory, info.base_name)
    if highest > 0 then
      return highest + 1
    else
      return config.get("start_version")
    end
  end
end

-- Handle version folder conflict (#27)
-- Returns: resolved_path, resolved_folder_name, or nil if user cancelled
local function handle_version_conflict(target_path, version_name, info, next_version)
  local msg = string.format(
    "Folder '%s' already exists!\n\nChoose action:\n" ..
    "YES = Increment version number (use next available)\n" ..
    "NO = Overwrite existing folder\n" ..
    "CANCEL = Do nothing",
    version_name
  )

  local result = reaper.ShowMessageBox(msg, "RASP - Version Conflict", 3)

  if result == 6 then
    -- version_digits controls minimum padding, not a maximum version number:
    -- keep searching past 999 instead of cancelling (review, PR #21).
    -- The bound only guards against a pathological fully-occupied range.
    local try_version = next_version
    local MAX_VERSION = 999999
    while try_version <= MAX_VERSION do
      local try_suffix = config.format_version(try_version)
      local try_name = info.base_name .. try_suffix
      local try_path = file_ops.join_path(info.parent_directory, try_name)
      if not file_ops.dir_exists(try_path) then
        return try_path, try_name
      end
      try_version = try_version + 1
    end
    return nil
  elseif result == 7 then
    return target_path, version_name
  else
    return nil
  end
end

-- Create a new versioned copy of the project (auto mode).
-- Uses Main_SaveProjectEx with option &8: save the FULL project to the given
-- path and set it as the new project filename (a true "Save As").
-- The &1/&2/&4 options are track-template flags (&1 = save selected tracks as
-- a track template, &2 = include media with the template, &4 = include
-- envelopes); passing 3 therefore saved a track template to the .rpp path
-- instead of a project (review, PR #21). No ReaScript option copies media
-- into the project directory -- auto mode saves the project file only; use
-- Native mode with "Copy all media into project directory" for
-- self-contained versions. The target folder is pre-created below.
function versioning.create_new_version_auto()
  local info, err = versioning.get_project_info()
  if not info then
    return false, err or "No project loaded"
  end
  
  local next_version = versioning.get_next_version(info)
  local version_suffix = config.format_version(next_version)
  local new_folder_name = info.base_name .. version_suffix
  local new_folder_path = file_ops.join_path(info.parent_directory, new_folder_name)
  
  -- Conflict handling (#27): ask the user when the target folder exists
  if file_ops.dir_exists(new_folder_path) then
    local resolved_path, resolved_name = handle_version_conflict(
      new_folder_path, new_folder_name, info, next_version
    )
    if not resolved_path then
      -- User cancelled: distinct status (nil) so callers can show a neutral
      -- message instead of an error (review, PR #21)
      return nil, "Operation cancelled"
    end
    new_folder_path = resolved_path
    new_folder_name = resolved_name
  end

  -- Pre-create the target folder so the save path always exists (option &8
  -- does not create directories).
  file_ops.create_directory(new_folder_path)
  if not file_ops.dir_exists(new_folder_path) then
    return false, "Could not create version folder: " .. new_folder_path
  end

  local new_rpp_name = new_folder_name .. ".rpp"
  local new_rpp_path = file_ops.normalize_path(
    file_ops.join_path(new_folder_path, new_rpp_name)
  )

  -- With the Overwrite conflict option the target .rpp may already exist, so
  -- existence alone does not prove the save succeeded (review, PR #21).
  -- Capture the modification time before saving and compare afterwards.
  local existed_before = file_ops.file_exists(new_rpp_path)
  local mtime_before = existed_before and (file_ops.file_mtime(new_rpp_path) or 0) or 0

  -- &8 = save the full project and set it as the new project filename
  reaper.Main_SaveProjectEx(info.project, new_rpp_path, 8)

  -- Main_SaveProjectEx returns void; verify by checking the file exists
  if not file_ops.file_exists(new_rpp_path) then
    return false, "Save failed: " .. new_rpp_path
  end
  if existed_before then
    local mtime_after = file_ops.file_mtime(new_rpp_path) or 0
    if mtime_after <= mtime_before then
      return false, "Save failed (project file unchanged): " .. new_rpp_path
    end
  end

  -- Existence and mtime cannot distinguish a full project save from a track
  -- template save (both write a file): project files start with
  -- <REAPER_PROJECT, track templates with <REAPER_TRACK_TEMPLATE
  -- (review, PR #21).
  if not file_ops.file_starts_with(new_rpp_path, "<REAPER_PROJECT") then
    return false, "Save did not produce a valid project file: " .. new_rpp_path
  end

  return true, string.format("Version %s created (project file only - media not copied)", new_folder_name)
end

-- Create a new version, mode determined by config (#26)
-- "native" opens Reaper's Save As dialog; "auto" versions programmatically
function versioning.create_new_version(mode)
  mode = mode or config.get("versioning_mode") or "auto"
  
  if mode == "native" then
    reaper.Main_OnCommand(40022, 0)
    return true, "Save As dialog opened"
  end
  
  return versioning.create_new_version_auto()
end

-- Get display string for current version
function versioning.get_version_display()
  local info, err = versioning.get_project_info()
  if not info then
    return "No project loaded"
  end
  
  if info.current_version then
    return string.format("v%d", info.current_version)
  else
    return "Not versioned"
  end
end

-- Get display string for project name
function versioning.get_project_display()
  local info, err = versioning.get_project_info()
  if not info then
    return "No project loaded"
  end
  
  return info.base_name
end

return versioning
