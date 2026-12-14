# atesoglu repository instructions

## Repo map

- `tools/go` — Go CLI tools and tests.
- `tools/scripts` — Podman-first developer scripts (`stack/`, `repos/`, `files/`).
- `tools/containers` — container and Compose definitions.
- `tools/provision` — Fedora-first machine provisioning, dependency contract, and PATH ownership.
- `knowledge-base` — reference material.
- `prompts` — reusable prompts that may become commands or skills.
- `tools/opencode` — the OpenCode harness payload and installer.

## Commands

- `make tools-test` — Go tests.
- `make tools-lint` — Go fmt/vet.
- `make lint` — ShellCheck, shfmt, and Go lint.
- `make compose-config` — optional Compose validation.
- `make tools-build` / `make tools-install` when relevant.
- `make setup` — provision this machine (alias for `make provision-apply`).
- `make provision-check` — read-only dependency, auth, and PATH report.
- `make provision-apply` — install/update packages, toolchains, PATH, then the OpenCode config.
- `make provision-test` — isolated provisioning tests with mock commands.
- `make verify` — run the configuration, provisioning, and test checks sequentially.
- `make opencode-configure` — install or update the managed OpenCode configuration.
- `make opencode-check` — verify the installed OpenCode harness is in sync.
- `make opencode-doctor` — report dependencies, models, permissions, and MCP status.
- `make opencode-test` — run the isolated harness smoke tests.
- `tools/opencode/configure.sh --profile NAME` — switch the active model profile.

Provisioning is human-run: `sudo` is hard-denied inside OpenCode. Do not add a
`sudo`-using Make target to agent workflows.

## Definition of done

- `make lint` and `make tools-test` pass.
- `make provision-test` passes when provisioning changes.
- `git diff --check` is clean.
- No CRLF line endings.
- Relevant docs are updated.

## Boundaries

- `make down` and `tools/scripts/stack/teardown.sh` are hard-denied in OpenCode. Ask the user to run them outside the agent if needed.
- Do not commit `.env` files or generated credentials.
- Do not switch to a paid model profile without explicit approval.
- Do not rewrite history or mass-rename files.
- Do not hand-edit installed files under the OpenCode config directory; change the payload and re-run `tools/opencode/configure.sh`.

## Tool availability

- `shellcheck` is required by `make lint`; provisioning owns installing it. If it is missing, report the gap rather than silently skipping lint.
