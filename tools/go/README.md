# Go CLI Tools

A multi-binary Go module: one module, one binary per directory under `cmd/`.

```text
tools/go/
├── go.mod      # module github.com/atesoglu/atesoglu/tools/go
├── Makefile    # build/install every binary under cmd/
└── cmd/        # one directory per binary
```

## Adding a Tool

```bash
mkdir -p cmd/mytool
$EDITOR cmd/mytool/main.go   # package main
make list                    # confirms mytool is picked up
```

The [Makefile](Makefile) globs `cmd/*`, so a new directory is built, installed and cleaned with no edit to the build files. CI picks it up for free too.

## Make Targets

Run `make` (or `make help`) for the list.

| Target | Effect |
| --- | --- |
| `make build` | Build every binary into `bin/` (git-ignored) |
| `make install` | `go install ./cmd/...` into `$GOBIN` (or `$(go env GOPATH)/bin`) |
| `make list` | Print the binaries that will be built |
| `make test` / `make vet` | `go test ./...` / `go vet ./...` |
| `make fmt` / `make fmt-check` | Format in place / fail if not gofmt-clean |
| `make tidy` | `go mod tidy` |
| `make clean` | Remove `bin/` |
| `make all` | tidy, fmt-check, vet, test, build |

`make tools-install` from the repo root does the same thing, via the root [Makefile](../../Makefile).

For one-time setup, run [`../provision/provision.sh`](../provision/provision.sh)
with `--apply`. It installs these CLIs into the Go binary directory and adds
that directory plus `tools/scripts/{stack,repos,files}` to the managed `PATH`
block. Alternatively, run `make install` and add the install directory to
`PATH` yourself.

The Makefile passes `-X main.version=$(git describe --tags --always --dirty)` in
`LDFLAGS`. Tools that declare a `version` variable can expose it; the current
tools do not provide a `-version` flag yet.

Cross-compiling is a `go build` away:

```bash
GOOS=linux GOARCH=amd64 go build -o bin/mytool-linux-amd64 ./cmd/mytool
```

## Conventions

- Keep `main.go` thin: parse flags, then call into reusable packages.
- Return errors up to a `run()` function and let `main` do the single `os.Exit`.
- Exit non-zero on failure and write diagnostics to stderr, so the tools compose with the Bash scripts in [tools/scripts/](../scripts).
- `bin/` and `dist/` are git-ignored.

## Current Tools

| Tool | Description |
|------|-------------|
| `commits` | Backfills a Git repository with empty commits over a date range |
| `rename` | Tidies filenames in a directory: strips prefixes, underscores to spaces |

`rename` previews with `-dry-run` and only rewrites regular files directly
inside the target directory:

```bash
rename -dry-run -strip SANET.ST ~/Documents
rename -strip SANET.ST ~/Documents
```