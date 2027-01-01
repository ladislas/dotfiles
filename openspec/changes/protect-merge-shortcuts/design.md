## Context

Git switches branches and pulls the gh default. Worktrunk merges into local main,
which need not be checked out. Neither command's success proves a new commit at HEAD.

## Goals / Non-Goals

Preserve the shortcuts, signed two-parent merges, checks and feature lease pushes.
Do not implement transactional rollback, rewrite commits for styling or replace Worktrunk.

## Decisions

- Share guards in the existing XDG Git directory. Use Git's merge message option
  and leave Worktrunk's native message alone.
- Check ancestry before starting and after rebase. Keep Worktrunk's second check
  in its pre-merge hook so failure stops both publication and cleanup.
- Disable ref updates only for these rebases. Refuse signed merges on Worktrunk
  versions that do not reliably honor signing rather than repair them afterward.

## Risks / Trade-offs

A push can succeed before a later hook or merge fails. Document recovery rather than
trying to undo published history. Older Worktrunk users may need to upgrade.
