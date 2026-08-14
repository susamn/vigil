# vigil — see CLAUDE.md for the working rules this Makefile enforces.
#
# `make check` runs exactly what CI runs. Run it before every PR.

SHELL := /bin/bash
.DEFAULT_GOAL := help

BIN        := bin
VERSION    ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo dev)
COMMIT     ?= $(shell git rev-parse --short HEAD 2>/dev/null || echo none)
DATE       ?= $(shell date -u +%Y-%m-%dT%H:%M:%SZ)

MODULE     := github.com/susamn/vigil
LDFLAGS    := -s -w \
              -X $(MODULE)/internal/version.Version=$(VERSION) \
              -X $(MODULE)/internal/version.Commit=$(COMMIT) \
              -X $(MODULE)/internal/version.Date=$(DATE)
GOFLAGS    := -trimpath

# Directories installed to. Override for packaging: make install DESTDIR=./pkg
DESTDIR    ?=
PREFIX     ?= /usr
LIBEXECDIR ?= $(PREFIX)/libexec
SYSCONFDIR ?= /etc
UNITDIR    ?= $(PREFIX)/lib/systemd/system

GO_PKGS    := ./...

# The repo starts with no Go packages. Go targets no-op until the first one lands,
# so `make check` is green from the first commit and stays the single gate.
HAS_GO     := $(shell find . -name '*.go' -not -path './web/*' -print -quit 2>/dev/null)

.PHONY: help
help: ## show this help
	@echo "vigil — make targets"
	@echo
	@grep -hE '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
	  | sort \
	  | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-22s\033[0m %s\n", $$1, $$2}'
	@echo
	@echo "  Run 'make check' before every PR — it is exactly what CI runs."

# ---------------------------------------------------------------- build

.PHONY: build
build: build-vigild build-vigil build-vigil-spawn ## build all binaries into ./bin

.PHONY: build-vigild
build-vigild: ## the root daemon
	@mkdir -p $(BIN)
	@if [ -d cmd/vigild ]; then \
	  go build $(GOFLAGS) -ldflags '$(LDFLAGS)' -o $(BIN)/vigild ./cmd/vigild; \
	else echo "skip: cmd/vigild does not exist yet"; fi

.PHONY: build-vigil
build-vigil: ## the CLI
	@mkdir -p $(BIN)
	@if [ -d cmd/vigil ]; then \
	  go build $(GOFLAGS) -ldflags '$(LDFLAGS)' -o $(BIN)/vigil ./cmd/vigil; \
	else echo "skip: cmd/vigil does not exist yet"; fi

.PHONY: build-vigil-spawn
build-vigil-spawn: ## the privsep helper — separate binary by design (ADR-002)
	@mkdir -p $(BIN)
	@if [ -d cmd/vigil-spawn ]; then \
	  go build $(GOFLAGS) -ldflags '$(LDFLAGS)' -o $(BIN)/vigil-spawn ./cmd/vigil-spawn; \
	else echo "skip: cmd/vigil-spawn does not exist yet"; fi

.PHONY: web
web: ## build the webapp (embedded into vigild)
	@if [ -f web/package.json ]; then cd web && npm ci && npm run build; \
	else echo "skip: web/ does not exist yet"; fi

.PHONY: web-dev
web-dev: ## vite dev server
	@cd web && npm run dev

.PHONY: dev
dev: ## run vigild unprivileged, in-tree state under ./.devdata (build tag: dev)
	@mkdir -p .devdata
	go run -tags dev ./cmd/vigild --dev --data ./.devdata

# ---------------------------------------------------------------- test

.PHONY: test
test: ## unit tests with race detector
	@if [ -n "$(HAS_GO)" ]; then go test -race -count=1 $(GO_PKGS); \
	  else echo "skip: no Go packages yet"; fi

.PHONY: test-cover
test-cover: ## unit tests with a coverage report
	@if [ -z "$(HAS_GO)" ]; then echo "skip: no Go packages yet"; exit 0; fi; \
	  go test -race -count=1 -coverprofile=coverage.out $(GO_PKGS) && \
	  go tool cover -func=coverage.out | tail -1

.PHONY: test-integration
test-integration: ## privileged tests — namespaces, uid drop, cgroups. NEEDS ROOT. Not run in CI.
	@if [ "$$(id -u)" != "0" ]; then \
	  echo "error: needs root (namespaces, uid drop, cgroups)"; \
	  echo "       sudo make test-integration"; exit 1; fi
	go test -tags integration -count=1 $(GO_PKGS)

.PHONY: test-e2e
test-e2e: ## Playwright UI and end-to-end
	@if [ -f web/package.json ]; then cd web && npx playwright test; \
	else echo "skip: web/ does not exist yet"; fi

.PHONY: fuzz
fuzz: ## short fuzz run over the parsers (vault header, recipe YAML)
	@for t in FuzzVaultHeader FuzzRecipeParse; do \
	  pkg=$$(grep -rl "func $$t(" --include='*_test.go' . 2>/dev/null | head -1); \
	  if [ -n "$$pkg" ]; then \
	    echo "fuzz $$t in $$(dirname $$pkg)"; \
	    go test -run '^$$' -fuzz "^$$t$$" -fuzztime=30s "./$$(dirname $$pkg)" || exit 1; \
	  else echo "skip: $$t not defined yet"; fi; \
	done

# ---------------------------------------------------------------- quality

.PHONY: fmt
fmt: ## format
	gofmt -s -w .

.PHONY: lint
lint: ## gofmt check + vet + staticcheck (if installed)
	@echo "==> gofmt"
	@out=$$(gofmt -s -l . 2>/dev/null); \
	  if [ -n "$$out" ]; then echo "not gofmt'd:"; echo "$$out"; exit 1; fi
	@echo "==> go vet"
	@if [ -n "$(HAS_GO)" ]; then go vet $(GO_PKGS); else echo "   no Go packages yet"; fi
	@echo "==> staticcheck"
	@if [ -z "$(HAS_GO)" ]; then echo "   no Go packages yet"; \
	  elif command -v staticcheck >/dev/null 2>&1; then staticcheck $(GO_PKGS); \
	  else echo "   staticcheck not installed — skipping (CI installs it)"; fi

.PHONY: tidy
tidy: ## go mod tidy, and fail if it changed anything
	@go mod tidy
	@status="$$(git status --porcelain -- go.mod go.sum)"; \
	  if [ -n "$$status" ]; then \
	    echo "go.mod/go.sum changed — commit the result of 'make tidy':"; \
	    echo "$$status"; \
	    exit 1; \
	  fi

.PHONY: schema-validate
schema-validate: ## validate the JSON Schema and the example recipes against it
	@echo "==> schema well-formed"
	@if ! ls schema/*.json >/dev/null 2>&1; then echo "   no schemas yet"; else \
	  for f in schema/*.json; do \
	    python3 -m json.tool "$$f" >/dev/null || { echo "invalid JSON: $$f"; exit 1; }; \
	    echo "   ok $$f"; \
	  done; fi
	@if [ -d internal/recipe ]; then \
	  echo "==> examples validate"; \
	  go run ./cmd/vigil recipe validate examples/*.yaml; \
	else echo "   validator not built yet — structural check only"; fi

.PHONY: check
check: lint test schema-validate fuzz ## everything CI runs — MUST be green before a PR
	@echo
	@echo "check: ok"

# ---------------------------------------------------------------- install

.PHONY: install
install: build ## install binaries, units, and tmpfiles/sysusers config
	install -Dm0755 $(BIN)/vigild      $(DESTDIR)$(PREFIX)/bin/vigild
	install -Dm0755 $(BIN)/vigil       $(DESTDIR)$(PREFIX)/bin/vigil
	install -Dm0755 $(BIN)/vigil-spawn $(DESTDIR)$(LIBEXECDIR)/vigil-spawn
	install -Dm0644 packaging/systemd/vigil.service   $(DESTDIR)$(UNITDIR)/vigil.service
	install -Dm0644 packaging/sysusers/vigil.conf     $(DESTDIR)$(PREFIX)/lib/sysusers.d/vigil.conf
	install -Dm0644 packaging/tmpfiles/vigil.conf     $(DESTDIR)$(PREFIX)/lib/tmpfiles.d/vigil.conf
	install -Dm0600 config/vigil.example.toml         $(DESTDIR)$(SYSCONFDIR)/vigil/config.toml.example
	@echo
	@echo "next: systemd-sysusers && systemd-tmpfiles --create && sudo vigil init"

.PHONY: uninstall
uninstall: ## remove installed files (leaves /var/lib/vigil alone)
	rm -f $(DESTDIR)$(PREFIX)/bin/vigild $(DESTDIR)$(PREFIX)/bin/vigil
	rm -f $(DESTDIR)$(LIBEXECDIR)/vigil-spawn
	rm -f $(DESTDIR)$(UNITDIR)/vigil.service
	rm -f $(DESTDIR)$(PREFIX)/lib/sysusers.d/vigil.conf
	rm -f $(DESTDIR)$(PREFIX)/lib/tmpfiles.d/vigil.conf
	@echo "left in place: /var/lib/vigil (your vault), /etc/vigil"

.PHONY: package
package: ## build a distributable tarball into ./dist
	@mkdir -p dist
	$(MAKE) install DESTDIR=$(CURDIR)/dist/root PREFIX=/usr
	tar -C dist/root -czf dist/vigil-$(VERSION).tar.gz .
	@echo "dist/vigil-$(VERSION).tar.gz"

.PHONY: clean
clean: ## remove build output
	rm -rf $(BIN) dist coverage.out web/dist
