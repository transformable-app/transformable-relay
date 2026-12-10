# Gemini CLI planning and review

Use Gemini CLI for planning before substantive implementation and for review before handoff.
Run it from the repository root.

## Project rules

- Read `README.md` and the relevant files under `docs/` before making changes.
- Inspect the React Native, TypeScript, Swift, and Xcode files that relate to the task.
- Preserve unrelated changes and existing functionality.
- Keep JavaScript and native iOS behavior consistent across their bridge and shared data contracts.
- Do not treat simulator builds or automated tests as proof of screen-sharing behavior on a physical iPhone and Cast TV.
- Follow `docs/hardware-test.md` when a task changes broadcast playback or session behavior.

## Setup

Install the official CLI:

```sh
npm install --global @google/gemini-cli
gemini --version
```

Start the CLI from this directory:

```sh
gemini
```

On first use, trust this project directory at the workspace prompt.
Select **Sign in with Google** and complete the browser sign-in.
Keep credentials outside this repository.

Use `/memory show` to check the context loaded by Gemini.
Do not assume the project has Gemini-specific settings unless they are present in the repository.

## Planning

Before substantive implementation, ask Gemini for a plan:

```bash
gemini --approval-mode=plan --prompt 'Plan this task: <task>. Read the project guidance and relevant code. Return affected files, implementation steps, native and JavaScript integration risks, and focused validation. Do not implement changes.'
```

Replace `<task>` with the actual requirements and constraints.
Give Gemini the nearest reference files and the expected behavior.
Check the plan against the code before implementation.
Resolve material gaps before changes.
Do not launch another Gemini process from inside a Gemini session.
Within Gemini, use `/plan <task>` instead.

## Review

After implementation and focused validation, ask Gemini to review the changes:

```bash
gemini --approval-mode=plan --prompt 'Review the current changes. Read README.md, git status --short, git diff, and git diff --cached. Inspect relevant untracked files and surrounding code. Report actionable bugs, regressions, native/JavaScript integration issues, and missing tests. Include severity, file, line, and reasoning. Do not edit files. State explicitly if there are no findings.'
```

For committed changes, give Gemini the exact base and head revisions.
Check each finding against the code.
Fix confirmed problems within the task scope.
Run relevant validation after fixes.
Request another focused review after material fixes.
Report unresolved findings and validation limits at handoff.
Treat Gemini output as advice, not proof that the code is correct.

## Execution and troubleshooting

Start Gemini from the repository root so it can read the project guidance and changed files.
Run application commands from their prescribed directories.
For headless planning and review, use `--approval-mode=plan` with `--prompt`.
Do not use `--yolo` or auto-edit mode.

A sandbox run can exit 41 with "When using Gemini API, you must specify the GEMINI_API_KEY environment variable."
This error alone does not prove that the user is logged out.
If this occurs, request the runner's standard execution approval for a host retry.
After approval, retry the same read-only command with existing CLI authentication.
Do not bypass approval with another tool.
Do not ask for an API key or change authentication settings because of this sandbox error.
If authentication also fails on the host, report the error without secrets.
Use the existing interactive Google sign-in when appropriate.
Do not rotate keys or change authentication settings without authorization.

Plan mode can deny shell commands, scripts, and Git inspection.
If inspection is denied, have the parent agent supply sanitized status, diffs, and relevant code through stdin or prompts.
Do not broaden Gemini permissions to bypass these limits.
Exclude `.env` files, tokens, keys, raw authentication settings, credential output, and private user data from supplied context.

Wait for process completion and a substantive planning or review response before reporting success.
During long runs, provide progress updates and poll the running command with the runner's session API.
If an interactive session hangs or produces only blank output, stop it cleanly.
Report partial reviews, exact blockers, and omitted steps honestly.

## Validation and failures

Use the validation commands documented in `README.md` and any task-specific guide.
The project provides `pnpm typecheck`, `pnpm test`, and `pnpm test:native` for focused automated checks.
Use the hardware procedure in `docs/hardware-test.md` for behavior that depends on a real iPhone, ReplayKit, Wi-Fi, or a Cast receiver.
Do not claim device playback, audio availability, memory use, or end-to-end delay was verified unless it was tested on hardware.
If Gemini cannot run, report the exact blocker and the omitted planning or review step.
