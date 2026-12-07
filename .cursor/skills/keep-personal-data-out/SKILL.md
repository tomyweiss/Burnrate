---
name: keep-personal-data-out
description: Keeps personal and work data out of Burnrate's code, tests, changelog, commits, and PR descriptions. Use when writing tests or fixtures modeled on real local data, changelog entries, commit messages, or PR descriptions, and whenever results were checked against someone's own usage cache, chats, or agents.
---

# Keep personal data out

Burnrate reads people's local Cursor, Grok Build, Grok Bot, and Claude Code data. Anything copied from that data into the repo or a PR is public.

Never put these in code, tests, fixtures, the changelog, commit messages, or PR descriptions:

- Titles and text of chats, sessions, Projects, tasks, agents, automations, or prompts
- Names of people, companies, customers, or repos, and ticket or PR numbers from other projects
- Real conversation, agent, or account ids, home paths like `/Users/<name>`, and emails
- Spend amounts, session counts, or other usage figures from someone's account

Instead:

- Use neutral placeholders such as `example/app`, `bc-project`, "Release checklist", `REL-5 Update docs`, and `/work/app`.
- Describe a live-data check by what it showed, not by the numbers. For example: "a Project with two workers is one session whose total includes both".
- Before committing or opening a PR, search the diff and the description for the names and ids you saw in local data.

If something already reached a pushed branch, fix it and squash the branch so the old commits can't land through a merge commit. Then force-push and edit the PR description.
