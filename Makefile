# Entry points for the whole atesoglu toolkit. Run `make` for the list.

.DEFAULT_GOAL := help
DIR ?= .
STRIP ?= SANET.ST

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
rename-files: ## Tidy filenames in DIR (default: .), stripping STRIP prefixes
	cd tools/go && go run ./cmd/rename -strip "$(STRIP)" "$(abspath $(DIR))"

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

# Linting
.PHONY: lint
lint: shell-lint tools-lint ## Run local lint checks (ShellCheck + Go)

.PHONY: shell-lint
shell-lint: ## Syntax-check and ShellCheck every script
	git ls-files --cached --others --exclude-standard '*.sh' | sort -u | xargs -r -n1 bash -n
	git ls-files --cached --others --exclude-standard '*.sh' | sort -u | xargs -r shellcheck -x --source-path=.

.PHONY: compose-config
compose-config: ## Validate optional Compose files (needs Compose v2)
	tools/scripts/stack/config.sh

# Clean
.PHONY: clean
clean: ## Remove build output
	$(MAKE) -C tools/go clean