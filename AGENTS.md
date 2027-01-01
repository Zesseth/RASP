# AGENTS.md — RASP

Guidance for AI agents (Mistral Vibe) working in this repository. Global
rules live in `~/.vibe/AGENTS.md`.

## Project purpose

Audio scripting project (RASP). Repositories live under `/mnt/data/Repos/`.

## Central AI memory

All notes, documentation, learnings and logs for this project are stored in
the central memory repository:

```
/mnt/data/Repos/ai-memory/projects/RASP/
```

At session start run `git -C /mnt/data/Repos/ai-memory pull --ff-only`.
After saving notes there, always commit and push ai-memory. Never store
API keys or other secrets in any repository.

## Pull requests — ALWAYS draft

- **Every PR is created as a draft** (`gh pr create --draft ...`). No exceptions.
- **Never mark a PR "Ready for review"** without the owner's explicit, per-PR
  approval. GitHub Copilot automatically reviews all non-draft PRs; the owner
  gates that step personally. Draft PRs are not touched by Copilot review.
- If asked to open a PR, always open it as draft and tell the owner it is
  waiting for their review. If asked to mark it ready, confirm first:
  "Marking this ready triggers automatic Copilot review — confirm?"
