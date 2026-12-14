# Entry points for the whole atesoglu toolkit. Run `make` for the list.

.DEFAULT_GOAL := help
RENAME_DIR ?= .
RENAME_STRIP ?= SANET.ST
RENAME_DRY_RUN ?=

.PHONY: help
help: ## Show this help
	@grep -hE '^[a-zA-Z_-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-20s %s\n", $$1, $$2}'

# Go CLI tools
.PHONY: tools-install
tools-install: ## Build and install the Go tools into $$GOBIN
	$(MAKE) -C tools/go install

.PHONY: tools-build
tools-build: ## Build the Go tools into tools/go/bin
	$(MAKE) -C tools/go build

.PHONY: tools-test
tools-test: ## Run the Go tests
	$(MAKE) -C tools/go test

.PHONY: tools-lint
tools-lint: ## Run Go linters (fmt, vet)
	$(MAKE) -C tools/go fmt-check
	$(MAKE) -C tools/go vet

# Container stack (database + observability)
.PHONY: up
up: ## Start the Podman stack and wait for health
	tools/scripts/stack/start.sh

.PHONY: stop
stop: ## Remove containers and network but keep all volumes
	tools/scripts/stack/stop.sh

.PHONY: down
down: ## Stop the stack and DELETE all volumes
	tools/scripts/stack/teardown.sh

.PHONY: status
status: ## Show Podman container state, health, and ports
	tools/scripts/stack/status.sh

.PHONY: logs
logs: ## Follow container logs
	tools/scripts/stack/logs.sh

.PHONY: psql
psql: ## Open a psql shell on the Postgres container
	tools/scripts/stack/psql.sh

.PHONY: backup
backup: ## Dump the database into backups/
	tools/scripts/stack/backup.sh

.PHONY: restore
restore: ## Restore a database dump
	tools/scripts/stack/restore.sh

# Scripts
.PHONY: clean-dotnet
clean-dotnet: ## Delete bin/ and obj/ directories in .NET projects
	tools/scripts/files/clean-dotnet.sh

.PHONY: rename-files
rename-files: ## Tidy filenames in RENAME_DIR (RENAME_DRY_RUN=1 previews)
	go -C tools/go run ./cmd/rename $(if $(RENAME_STRIP),-strip '$(RENAME_STRIP)') $(if $(RENAME_DRY_RUN),-n) '$(abspath $(RENAME_DIR))'

# OpenCode harness
.PHONY: opencode-configure
opencode-configure: ## Install or update the managed OpenCode configuration
	tools/opencode/configure.sh

.PHONY: opencode-check
opencode-check: ## Report drift in the managed OpenCode configuration
	tools/opencode/configure.sh --check

.PHONY: opencode-doctor
opencode-doctor: ## Report OpenCode dependencies, models, permissions, and MCP
	tools/opencode/configure.sh --doctor

.PHONY: opencode-test
opencode-test: ## Run the isolated OpenCode harness smoke tests
	tools/opencode/tests/smoke.sh

# Provisioning
.PHONY: setup
setup: provision-apply ## Provision this machine (alias for provision-apply)

.PHONY: provision-check
provision-check: ## Check the provisioned environment (read-only)
	tools/provision/provision.sh --check

.PHONY: provision-apply
provision-apply: ## Install/update the environment, PATH, and OpenCode config
	tools/provision/provision.sh --apply

.PHONY: provision-dry-run
provision-dry-run: ## Print the resolved provisioning plan without changing anything
	tools/provision/provision.sh --apply --dry-run

.PHONY: provision-test
provision-test: ## Run the isolated provisioning tests
	tools/provision/tests/provision.sh

# Verification
.PHONY: verify
verify: ## Run the configuration, provisioning, and test checks sequentially
	$(MAKE) opencode-check
	$(MAKE) opencode-test
	$(MAKE) tools-test
	$(MAKE) provision-check
	$(MAKE) lint

# Linting
.PHONY: lint
lint: shell-lint tools-lint ## Run local lint checks (ShellCheck, shfmt, Go)

.PHONY: shell-lint
shell-lint: ## Syntax-check, ShellCheck, and shfmt every script
	git ls-files --cached --others --exclude-standard '*.sh' | sort -u | xargs -r -n1 bash -n
	git ls-files --cached --others --exclude-standard '*.sh' | sort -u | xargs -r shellcheck -x --source-path=.
	git ls-files --cached --others --exclude-standard '*.sh' | sort -u | xargs -r shfmt -d

.PHONY: compose-config
compose-config: ## Validate optional Compose files (needs Compose v2)
	tools/scripts/stack/config.sh

# Clean
.PHONY: clean
clean: ## Remove build output
	$(MAKE) -C tools/go clean