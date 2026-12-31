# Instructions for agents and contributors

Read [README.md](README.md) first. The rules of
[taskto's AGENTS.md](https://github.com/taskto-ai/taskto/blob/main/AGENTS.md) hold here too:

- Every change is a pull request with a green check, squash-merged.
- No comments in scripts. Workflow files may have them.
- No secrets, private hosts, people's names, or issue and ticket numbers.
- GitHub-hosted runners only, actions pinned by commit, the least permissions that work.
- Never make, ask for, read or commit a private signing key, and never sign a catalog. Only the
  owner does, on their own computer. Tests make throwaway keys and delete them.
- `public-keys.txt` never changes after it is first merged, and neither does `replaced_by` in
  `scripts/common.sh`. Replacing the keys is the owner's own decision and work (README.md).
- `catalog.json` is built by the tool, never edited. A change to it removes `catalog.json.sig`.
- A published file never changes. Add a new version.
