--[[
  RASP Archiving Module
  
  Handles project archiving logic:
  - Find all version folders for a project
  - Determine which versions should be archived
  - Move old versions to archive destination
]]--

local archiving = {}

-- Load dependencies
local config = require("config")
local file_ops = require("file_operations")
local versioning = require("versioning")

-- Collapse "." and ".." components in an absolute Linux path textually, so
-- reference comparisons do not need a realpath subprocess per reference.
local function collapse_dot_components(path)
  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then
      table.remove(parts)
    elseif part ~= "." then
      table.insert(parts, part)
    end
  end
  return "/" .. table.concat(parts, "/")
end

-- Extract file references from an .rpp project file. Quoted strings that look
-- like paths (contain a separator or a file extension) are resolved against
-- the .rpp's own directory and returned as absolute, dot-collapsed paths.
-- Best-effort safety net: false positives only make archiving more cautious.
local function scan_rpp_references(rpp_path)
  local refs = {}
  local f = io.open(rpp_path, "r")
  if not f then return refs end
  local rpp_dir = file_ops.get_directory(file_ops.normalize_path(rpp_path))
  for line in f:lines() do
    for quoted in line:gmatch('"([^"]+)"') do
      if quoted:find("[/\\]") or quoted:match("%.%w+$") then
        local p = file_ops.normalize_path(quoted)
        if not p:match("^/") and rpp_dir then
          p = file_ops.join_path(rpp_dir, p)
        end
        if p:match("^/") then
          table.insert(refs, collapse_dot_components(p))
        end
      end
    end
  end
  f:close()
  return refs
end

-- True when ref points at dir or anywhere beneath it. Compares against both
-- the canonical (symlink-resolved) and the plain normalized form of dir.
local function ref_under_dir(ref, dir_canonical, dir_plain)
  for _, d in ipairs({ dir_canonical, dir_plain }) do
    if d and (ref == d or ref:sub(1, #d + 1) == d .. "/") then
      return true
    end
  end
  return false
end

-- List the .rpp files directly inside a directory (non-recursive).
local function list_rpp_files(dir)
  local files = {}
  local i = 0
  while true do
    local name = reaper.EnumerateFiles(dir, i)
    if not name then break end
    if name:lower():match("%.rpp$") then
      table.insert(files, file_ops.join_path(dir, name))
    end
    i = i + 1
  end
  return files
end

-- Find all version folders for a project in the parent directory
-- Only matches exact project name or project name with version suffix
function archiving.find_all_versions(parent_dir, base_name)
  if not parent_dir then return {} end
  
  local versions = {}

  local i = 0
  while true do
    local subdir = reaper.EnumerateSubdirectories(parent_dir, i)
    if not subdir then break end
    
    -- Check if this directory matches our naming pattern EXACTLY
    -- Valid: "ProjectName" (version 0) or "ProjectName_v001" (version 1)
    -- Invalid: "ProjectName_remix_v001" or "ProjectNameExtra"
    
    if subdir == base_name then
      -- Exact match without version suffix = version 0
      table.insert(versions, {
        name = subdir,
        version = 0,
        path = file_ops.join_path(parent_dir, subdir)
      })
    elseif subdir:sub(1, #base_name) == base_name then
      -- Match the stripped base name instead of requiring the current padding
      -- width: existing folders like "Song_v2", or "_v002" folders after the
      -- digit setting changed, are still valid versions (review, PR #21).
      -- "ProjectName_extra_v001" still does not match (stripped base differs).
      if config.strip_version_suffix(subdir) == base_name then
        local version = config.parse_version(subdir)
        if version then
          table.insert(versions, {
            name = subdir,
            version = version,
            path = file_ops.join_path(parent_dir, subdir)
          })
        end
      end
    end
    
    i = i + 1
  end
  
  -- Sort by version number
  table.sort(versions, function(a, b) return a.version < b.version end)
  
  return versions
end

-- Get versions that should be archived based on current version and keep count
-- Never includes the current active version
function archiving.get_versions_to_archive(current_version, versions_to_keep)
  local info = versioning.get_project_info()
  if not info then
    return {}, "No project loaded"
  end
  
  -- Find all versions
  local all_versions = archiving.find_all_versions(info.parent_directory, info.base_name)
  
  if #all_versions == 0 then
    return {}, "No versioned folders found"
  end
  
  -- Determine which versions to archive
  local to_archive = {}
  local cutoff_version = current_version - versions_to_keep

  -- Exclude projects open in ANY REAPER tab by canonical path (review,
  -- PR #21): version-number comparison alone cannot protect them, and the
  -- previously active tab is not the only one that matters. Falls back to
  -- the current project's directory if enumeration returns nothing.
  local open_dirs = versioning.get_open_project_dirs()
  local current_dir = info.directory and file_ops.canonical_path(info.directory) or nil
  if current_dir and not open_dirs[current_dir] then
    open_dirs[current_dir] = true
  end

  -- Exclude a version folder when it IS an open project's directory or
  -- CONTAINS one (e.g. /projects/Song_v001/Edits/Edit.rpp open in another tab
  -- protects all of Song_v001), not only on exact directory match
  -- (review, PR #21).
  local sep = file_ops.get_separator()
  local function contains_open_project(ver_canonical)
    for dir in pairs(open_dirs) do
      if dir == ver_canonical or dir:sub(1, #ver_canonical + 1) == ver_canonical .. sep then
        return true
      end
    end
    return false
  end

  for _, ver in ipairs(all_versions) do
    local ver_path = file_ops.canonical_path(ver.path)
    if not contains_open_project(ver_path) and ver.version <= cutoff_version and ver.version ~= current_version then
      -- Archive old versions, but never a project open in any REAPER tab or
      -- the current version, even when it would be below the cutoff.
      table.insert(to_archive, ver)
    end
  end
  
  return to_archive, nil
end

-- Show confirmation dialog for archiving
-- Returns: "yes" (proceed), "no" (cancel), or nil if no versions to archive
function archiving.show_archive_confirmation(to_archive, archive_dest)
  if #to_archive == 0 then
    return nil
  end
  
  -- Build list of versions
  local version_list = ""
  for _, ver in ipairs(to_archive) do
    local version_display = ver.version == 0 and "(v0 - original)" or ""
    version_list = version_list .. "  • " .. ver.name .. " " .. version_display .. "\n"
  end
  
  local message = string.format(
    "Archive and REMOVE the following versions from source?\n\n%s\nDestination: %s\n\nThis action cannot be undone.",
    version_list,
    archive_dest
  )
  
  -- 1 = OK/Cancel, 4 = Yes/No
  local result = reaper.ShowMessageBox(message, "Archive Confirmation", 4)
  
  -- 6 = Yes, 7 = No
  if result == 6 then
    return "yes"
  else
    return "no"
  end
end

-- Show dialog when archive destination already has a version
-- Returns: "skip", "replace", or "cancel"
function archiving.show_existing_version_dialog(version_name)
  local message = string.format(
    "\"%s\" already exists in archive.\n\n• Yes = Skip this version\n• No = Replace existing archive\n• Cancel = Abort entire operation",
    version_name
  )
  
  -- 3 = Yes/No/Cancel
  local result = reaper.ShowMessageBox(message, "Version Already Exists", 3)
  
  -- 6 = Yes (Skip), 7 = No (Replace), 2 = Cancel
  if result == 6 then
    return "skip"
  elseif result == 7 then
    return "replace"
  else
    return "cancel"
  end
end

-- Archive versions by moving them to archive destination
-- Shows confirmation dialog and handles existing archives
function archiving.archive_versions(archive_dest, versions_to_keep)
  -- Validate archive destination
  if not archive_dest or archive_dest == "" then
    return false, "Archive destination not set"
  end
  
  -- Create archive destination if it doesn't exist
  if not file_ops.dir_exists(archive_dest) then
    file_ops.create_directory(archive_dest)
    if not file_ops.dir_exists(archive_dest) then
      return false, "Could not create archive destination: " .. archive_dest
    end
  end
  
  -- Get project info
  local info = versioning.get_project_info()
  if not info then
    return false, "No project loaded"
  end

  -- Reject archive destinations that overlap the source (review, PR #21):
  -- if the destination is the project's parent directory, every dest_path
  -- equals its source path and "Replace" would delete the only copy before
  -- the copy runs. Paths are canonicalized so aliases like "/projects/."
  -- or symlinks cannot bypass the check.
  local dest_root = file_ops.canonical_path(archive_dest)
  local parent_norm = info.parent_directory and file_ops.canonical_path(info.parent_directory) or nil
  if parent_norm and dest_root == parent_norm then
    return false, "Archive destination must not be the project's parent directory (it contains the source versions)"
  end
  
  -- Get current version
  local current_version = info.current_version or 0
  
  -- Get versions to archive
  local to_archive, err = archiving.get_versions_to_archive(current_version, versions_to_keep)
  if err then
    return false, err
  end
  
  if #to_archive == 0 then
    return true, "No versions to archive"
  end
  
  -- Show confirmation dialog
  local confirm = archiving.show_archive_confirmation(to_archive, archive_dest)
  if confirm ~= "yes" then
    return true, "Archiving cancelled by user"
  end
  
  -- Archive each version (copy then delete source)
  local archived_count = 0
  local skipped_count = 0
  local errors = {}
  local warnings = {}
  local open_dirs = versioning.get_open_project_dirs()
  if info.directory then
    open_dirs[file_ops.canonical_path(info.directory)] = true
  end

  -- References from projects we keep: retained (non-archived) versions and
  -- every open project. Deleting a source folder that one of these references
  -- would break the retained project, so such sources are skipped
  -- (review, PR #21). Open projects are scanned from their on-disk .rpp,
  -- which can lag unsaved in-memory changes.
  local protected_refs = {}
  local archive_set = {}
  for _, ver in ipairs(to_archive) do
    archive_set[ver.name] = true
  end
  for _, ver in ipairs(archiving.find_all_versions(info.parent_directory, info.base_name)) do
    if not archive_set[ver.name] then
      for _, rpp in ipairs(list_rpp_files(ver.path)) do
        for _, ref in ipairs(scan_rpp_references(rpp)) do
          table.insert(protected_refs, ref)
        end
      end
    end
  end
  for _, p in ipairs(versioning.get_open_projects()) do
    for _, ref in ipairs(scan_rpp_references(p.path)) do
      table.insert(protected_refs, ref)
    end
  end

  for _, ver in ipairs(to_archive) do
    local dest_path = file_ops.join_path(archive_dest, ver.name)

    -- Per-version overlap guard, checked before any deletion (review, PR #21):
    -- reject when the destination equals the source, sits inside it, is an
    -- ancestor of it, or would contain a project open in any REAPER tab.
    -- Canonicalized paths so dot-component and symlink aliases cannot bypass
    -- the guard.
    local src_norm = file_ops.canonical_path(ver.path)
    local dest_norm = file_ops.canonical_path(dest_path)
    local sep = file_ops.get_separator()
    local dest_is_ancestor_of_src = src_norm:sub(1, #dest_norm + 1) == dest_norm .. sep
    local dest_contains_open_project = false
    for dir in pairs(open_dirs) do
      if dir == dest_norm or dir:sub(1, #dest_norm + 1) == dest_norm .. sep then
        dest_contains_open_project = true
        break
      end
    end
    if dest_norm == src_norm
      or dest_norm:sub(1, #src_norm + 1) == src_norm .. sep
      or dest_is_ancestor_of_src
      or dest_contains_open_project
    then
      table.insert(errors, "Archive destination overlaps the source or open project, skipped: " .. ver.name)
      goto continue
    end

    -- Skip when a retained or open project references files beneath this
    -- source: deleting it would break those projects (review, PR #21).
    local src_plain = collapse_dot_components(file_ops.normalize_path(ver.path))
    local source_referenced = false
    for _, ref in ipairs(protected_refs) do
      if ref_under_dir(ref, src_norm, src_plain) then
        source_referenced = true
        break
      end
    end
    if source_referenced then
      skipped_count = skipped_count + 1
      table.insert(warnings, "Skipped " .. ver.name .. ": a retained or open project references files inside it")
      goto continue
    end

    -- Check if destination already exists
    if file_ops.dir_exists(dest_path) then
      local action = archiving.show_existing_version_dialog(ver.name)
      
      if action == "cancel" then
        return false, string.format("Archiving aborted. Archived %d version(s) before cancellation.", archived_count)
      elseif action == "skip" then
        skipped_count = skipped_count + 1
        goto continue
      elseif action == "replace" then
        -- Delete existing archive
        local del_success, del_err = file_ops.delete_directory(dest_path)
        if not del_success then
          table.insert(errors, "Could not remove existing archive: " .. ver.name .. " - " .. (del_err or "unknown error"))
          goto continue
        end
      end
    end
    
    -- Copy directory to archive location
    local success, copy_err = file_ops.copy_directory(ver.path, dest_path)
    
    if success then
      -- Verify copy succeeded before deleting source
      if file_ops.dir_exists(dest_path) then
        -- The archived copy must not still reference the source (e.g.
        -- absolute media paths): deleting the source would break the archive
        -- itself. Keep the source in that case (review, PR #21).
        local dest_references_source = false
        for _, rpp in ipairs(list_rpp_files(dest_path)) do
          for _, ref in ipairs(scan_rpp_references(rpp)) do
            if ref_under_dir(ref, src_norm, src_plain) then
              dest_references_source = true
              break
            end
          end
          if dest_references_source then break end
        end
        if dest_references_source then
          archived_count = archived_count + 1
          table.insert(warnings, "Kept source of " .. ver.name .. ": the archived copy still references source paths")
          goto continue
        end
        -- Delete source directory
        local del_success, del_err = file_ops.delete_directory(ver.path)
        if del_success then
          archived_count = archived_count + 1
        else
          table.insert(errors, "Archived but could not delete source: " .. ver.name .. " - " .. (del_err or "unknown error"))
        end
      else
        table.insert(errors, "Copy verification failed: " .. ver.name)
      end
    else
      table.insert(errors, "Failed to archive: " .. ver.name .. " - " .. (copy_err or "unknown error"))
    end
    
    ::continue::
  end
  
  local warning_summary = #warnings > 0 and ("\n" .. table.concat(warnings, "\n")) or ""

  if #errors > 0 then
    local error_summary = table.concat(errors, "\n")
    return false, string.format("Archived %d/%d versions, skipped %d, errors:\n%s%s",
      archived_count, #to_archive, skipped_count, error_summary, warning_summary)
  end
  
  local msg = string.format("Successfully archived %d version(s)", archived_count)
  if skipped_count > 0 then
    msg = msg .. string.format(", skipped %d", skipped_count)
  end
  msg = msg .. warning_summary
  
  return true, msg
end

return archiving
