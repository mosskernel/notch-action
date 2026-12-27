# Sets up a clone for development. Everything else is a Target in notch.toml:
# `notch project` lists them and `notch run <target>` runs them.
.DEFAULT_GOAL := dev-setup
.PHONY: dev-setup

# The hooks path comes first, so it is set even when an install fails.
dev-setup:
	@git config core.hooksPath .githooks
	@python3 -m venv .tools
	@.tools/bin/pip install --quiet --disable-pip-version-check -r lint-requirements.txt
	@bash scripts/install-notch.sh
	@dir="$${NOTCH_INSTALL_DIR:-$$HOME/.local/bin}"; \
	case ":$$PATH:" in \
		*":$${dir%/}:"* | *":$${dir%/}/:"*) ;; \
		*) echo "warning: $$dir is not on the PATH" >&2 ;; \
	esac
