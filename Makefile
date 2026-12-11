# Package entry points; `make help` lists them. CI runs exactly these targets
# after installing the toolchain, so every CI job reproduces locally.
CORE ?= ../swift-tailscale
# The ASan run suppresses only swift-certificates' process-lifetime trust-root cache
# (scripts/lsan-suppressions.txt). Deeper allocation stacks let the suppression
# reach that frame, below ASan's default 30.
ASAN_ENVIRONMENT = LSAN_OPTIONS="$${LSAN_OPTIONS:+$$LSAN_OPTIONS:}suppressions=$(CURDIR)/scripts/lsan-suppressions.txt:print_suppressions=1" \
	ASAN_OPTIONS="$${ASAN_OPTIONS:+$$ASAN_OPTIONS:}malloc_context_size=128"
include $(CORE)/scripts/package.mk

.PHONY: docs docs-contributor

docs: ## Public DocC archive
	$(PYTHON) $(CORE)/scripts/docs.py consumer --package-path "$(CURDIR)" $(ARGS)

docs-contributor: ## DocC archive including package declarations
	$(PYTHON) $(CORE)/scripts/docs.py contributor --package-path "$(CURDIR)" $(ARGS)
