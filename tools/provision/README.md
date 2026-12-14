# Provisioning

Fedora-first machine provisioning for this repository. `provision.sh` owns
everything that changes the machine: OS packages, OpenCode, language
toolchains, the repository Go CLIs, the managed `PATH` block, and optional
interactive authentication.

OpenCode configuration stays in [`../opencode/configure.sh`](../opencode/configure.sh).
It is config-only and is invoked last by `provision.sh --apply`.

## Safety model

- Checking is the default. It never installs, edits `PATH`, or runs
  `configure.sh`.
- Only `--apply` changes the machine. `--apply --dry-run` prints the resolved
  plan and changes nothing.
- `--apply` always registers the managed `PATH` block and always runs
  `configure.sh` with no arguments after successful installs. There is no
  opt-out.
- Provisioning is a human-run command because it may use `sudo`. OpenCode
  agents hard-deny `sudo`.
- Authentication is opt-in, interactive, and never stores secrets in this
  repository.
- Package installs and toolchain upgrades are not automatically uninstalled.
  Go and Node keep versioned directories behind a `current` symlink so a
  failed upgrade can be rolled back.

## Fresh machine

`provision.sh` lives in this repository and is not a standalone installer.
On a new Fedora installation:

1. Install Git if it is missing. Fedora Workstation normally includes it;
   minimal installs may not.

   ```bash
   sudo dnf install -y git
   ```

2. Clone the repository. HTTPS avoids needing an SSH key before provisioning.

   ```bash
   git clone https://github.com/atesoglu/atesoglu.git
   cd atesoglu
   ```

3. Review the plan, then apply it. `--apply` needs a normal terminal because
   it runs `sudo -v`; OpenCode agents deny `sudo`.

   ```bash
   tools/provision/provision.sh --apply --dry-run
   tools/provision/provision.sh --apply
   ```

4. Load the managed `PATH` block in the current shell:

   ```bash
   source ~/.bashrc
   ```

5. Verify the result:

   ```bash
   make verify
   make opencode-doctor
   ```

Preconditions:

- A traditional dnf-based Fedora release. Silverblue and other ostree images
  need package layering instead of `dnf install`.
- An account allowed to use `sudo`, typically one in the `wheel` group.
- Network access to Fedora repositories, GitHub releases, and the language
  toolchain download sites.
- Bash as the login shell. `zsh` and `fish` users receive manual `PATH`
  instructions.

`--apply` installs and configures software; it does not authenticate anything.
Run `tools/provision/provision.sh --auth all` afterwards, or choose `gh`, `az`,
or `opencode`, to complete the interactive logins. VS Code extensions,
settings, and sign-in remain manual.

Versions follow upstream channels rather than pins: Go and Rust track the
latest stable, Node.js and .NET track LTS, and OpenCode upgrades from the V2
channel on every apply; the contract requires 2.5.1 or newer. A machine
provisioned later can therefore have newer versions than an older one. The
versions actually installed are recorded in the state file.

## Quick start

From an existing checkout:

```bash
# Read-only report; exits nonzero if a selected dependency is missing
tools/provision/provision.sh --check

# Print the resolved plan without changing anything
tools/provision/provision.sh --apply --dry-run

# Install/update everything, register PATH, then apply the OpenCode config
tools/provision/provision.sh --apply

# Pick up the PATH block in the current terminal
source ~/.bashrc
```

The root `Makefile` wraps the common paths:

```bash
make setup             # alias for make provision-apply
make provision-check
make provision-dry-run
make provision-apply
make provision-test
make verify            # opencode-check, opencode-test, tools-test,
                       # provision-check, then lint
```

## Modes

| Command | Effect |
| --- | --- |
| `provision.sh` / `--check` | Report dependencies, auth, and `PATH`; never changes anything |
| `--apply` | Install all selected groups, repository Go CLIs, `PATH`, then `configure.sh` |
| `--apply --dry-run` | Print the resolved plan; no installers, `sudo`, `PATH` edits, or `configure.sh` |
| `--register-path` | Repair/replace the managed `PATH` block only |
| `--unregister-path` | Remove the managed and legacy `register.sh` blocks only |
| `--auth gh\|az\|opencode\|all` | Report auth and run the missing interactive logins |
| `--help` | Usage |

Options:

- `--groups LIST` — comma-separated groups. `--apply` always includes `core`
  and always installs the repository Go CLIs, even when groups are narrowed.
- `--rc FILE` — bash startup file override (default: `~/.bashrc`). Used by
  tests and nonstandard bash setups.
- `--yes` — non-interactive confirmation for `--apply` and `PATH` edits.

Bash only. `zsh` and `fish` users get manual `PATH` instructions rather than a
rewritten startup file.

## Groups

| Group | Contents |
| --- | --- |
| `core` | OpenCode, Git, jq, curl, make, tar, gzip, xz, ShellCheck, shfmt, Go, gofmt |
| `workflow` | GitHub CLI (`gh`) |
| `markdown` | prettier, markdownlint-cli2, and the Node LTS runtime they need |
| `cpp` | clang, clang-format, clang-tidy |
| `azure` | Azure CLI (`az`) from Fedora |
| `editor` | VS Code (`code`) |
| `go` | Go toolchain and `gofmt` (also in `core`) |
| `dotnet` | .NET LTS SDK |
| `node` | Node.js LTS and npm |
| `rust` | Rust stable and rustfmt |
| `stack` | Podman |
| `repos` | `python3` and the Azure CLI needed by `list-all-repos.sh` |

`az` belongs to both `azure` and `repos`, so `--groups repos` works on its own.
`node` and `npm` belong to both `node` and `markdown`, so `--groups markdown`
installs the Node LTS runtime that prettier and markdownlint-cli2 need.
`core` is mandatory for `--apply`; a plain `--apply` selects every group.

## Requirements contract

[`requirements.tsv`](requirements.tsv) is shared with
`tools/opencode/configure.sh --doctor`, so provisioning and the dependency
report cannot drift apart. It has seven tab-separated columns:

```text
command  required  min_version  purpose  group  source  spec
```

`required` is `yes` or `no`. `min_version` is `any` or a dotted version.
`group` may be comma-separated. Supported sources:

| Source | Meaning |
| --- | --- |
| `dnf` | Fedora package; `spec` is the package name |
| `microsoft` | VS Code from Microsoft's Fedora repository |
| `opencode` | OpenCode V2 installer (`https://opencode.ai/v2/install`) |
| `tarball` | Official Go or Node.js tarball with checksum verification |
| `go-install` | `go install` module path and version |
| `npm` | Global npm CLI installed under `~/.local` |
| `dotnet-install` | `dotnet-install.sh` channel |
| `rustup` | Rust stable through rustup |
| `provided` | Installed by another requirement (`go` or `node`) |

The parser is [`lib/requirements.sh`](lib/requirements.sh). Malformed rows,
invalid required flags or minimum versions, and unsupported sources fail before
any installation.

## Apply pipeline

1. Validate `requirements.tsv`, groups, platform, architecture, `sudo` (when
   needed), and the rc file.
2. Install/upgrade the selected `dnf` packages, including Fedora's
   `azure-cli`.
3. Install/upgrade OpenCode with the V2 installer and `--no-modify-path`.
4. Install latest stable Go into `~/.local/go/<version>`, then switch `current`.
5. Install `go install` tools (currently shfmt) into `GOBIN`.
6. Install current Node.js LTS into `~/.local/node/<version>`, then switch
   `current`.
7. Install/update Rust stable through rustup.
8. Install the .NET LTS SDK into `~/.dotnet`.
9. Install npm CLIs into `~/.local`.
10. Add Microsoft's VS Code repository, importing the signing key, and install
    VS Code. Fall back to the official tarball when the repository or RPM is
    unavailable.
11. Install/update the repository Go CLIs with
    `GOBIN=... make -C tools/go install`, deriving the expected names from
    `make -s -C tools/go list`.
12. Export the managed `PATH` for the current process and write the managed
    block to the rc file.
13. Run `tools/opencode/configure.sh` with no arguments. If it fails, the
    installed environment is left intact and the rerun command is printed.

OpenCode 1.x and 2.x have separate installers. Provisioning always uses
`https://opencode.ai/v2/install`; the unversioned `https://opencode.ai/install`
installs the V1 line and overwrites the V2 binary.

Azure CLI comes from Fedora because Microsoft's current RHEL RPM requires
`python3.12`, which current Fedora releases do not ship.

Microsoft's VS Code repository can lag the current stable release. Provisioning
reports the installed version; use the tarball fallback if the RPM is stale.

## Managed PATH block

```text
# >>> atesoglu provision (managed by tools/provision/provision.sh) >>>
<repo>/tools/scripts/stack
<repo>/tools/scripts/repos
<repo>/tools/scripts/files
~/.local/go/current/bin
~/.local/node/current/bin
~/.cargo/bin
~/.dotnet
~/.dotnet/tools
~/.opencode/bin
~/.local/bin
<GOBIN or ~/go/bin>
# <<< atesoglu provision <<<
```

The block is rewritten in place, so repeated runs and repository moves stay
clean. The legacy `register.sh` block is removed by both `--apply` and
`--register-path`. `tools/scripts/lib` is sourced, never executed, and is
never added to `PATH`.

Before the first edit, the rc file is copied to
`${XDG_STATE_HOME:-$HOME/.local/state}/atesoglu-provision/backups/<UTC timestamp>/`.
Writes go through a temporary file in the same directory and an atomic rename.
`--unregister-path` removes only the managed blocks and leaves unrelated rc
content untouched.

## Authentication

Reporting is read-only: `gh auth status`, `az account show`, and
`opencode auth list`. `--auth gh`, `--auth az`, and `--auth opencode` run the
matching login when needed; `--auth all` visits all three. Auth commands require
an interactive terminal and never install packages. VS Code sign-in, settings
sync, and extensions remain manual.

## State and tests

Installed versions are recorded in
`${XDG_STATE_HOME:-$HOME/.local/state}/atesoglu-provision/versions.tsv`.

[`tests/provision.sh`](tests/provision.sh) uses temporary homes, a mock `PATH`,
a fake OS release, and mock installers. It covers check/apply/dry-run, group
selection, malformed contracts, `sudo` preflight, Microsoft repository
selection, VS Code fallback, Go symlink switching, `PATH` migration, backups,
unregistration, auth routing, and the `configure.sh` ordering contract. It
never touches the real `PATH` or installs packages.

```bash
tools/provision/tests/provision.sh
make provision-test
```

## Troubleshooting

- **OpenCode reports 1.x after apply** — the V1 installer overwrote the V2
  binary. Re-run provisioning from a current checkout; it uses
  `https://opencode.ai/v2/install`.
- **`shellcheck` or `shfmt` missing** — run `provision.sh --apply --groups core`
  or install them manually. `make lint` requires ShellCheck and shfmt.
- **Microsoft repository unavailable** — VS Code uses the official tarball.
- **Azure CLI package is old or missing** — Fedora's `azure-cli` package lags
  slightly; update Fedora or install Azure CLI manually if the package is not
  available for the current release.
- **VS Code is older than expected** — the RPM repository can lag. Remove the
  RPM and re-run `--apply --groups editor` to use the tarball fallback.
- **`source` did not update the current shell** — run
  `source ~/.bashrc`, or open a new terminal.
- **`--apply` fails before installing** — check the platform (`ID=fedora`),
  `sudo -v`, and whether the rc file is writable. Provisioning fails early by
  design.
