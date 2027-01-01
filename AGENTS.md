# Instructions for agents and contributors

Read [README.md](README.md) first. The rules of
[taskto's AGENTS.md](https://github.com/taskto-ai/taskto/blob/main/AGENTS.md) hold here too:

- Every change is a pull request with a green check, squash-merged.
- No comments in scripts. Workflow files may have them.
- No secrets, private hosts, people's names, or issue and ticket numbers.
- GitHub-hosted runners only, actions pinned by commit, the least permissions that work.
- Never ask for, read, print or commit a private signing key or its passphrase, and never put one on
  GitHub or in CI. Sign or renew a catalog only when that is your task, on the project's signing machine
  and by the steps in README.md: read the scripts and compare the keys first. Tests make throwaway keys
  and delete them.
- `public-keys.txt` never changes after it is first merged, and neither does `replaced_by` in
  `scripts/common.sh`, unless the owner decides to replace the keys (README.md).
- `catalog.json` is built by the tool, never edited. A change to it removes `catalog.json.sig`.
- A published file never changes. Add a new version.
