# Makefile — developer conveniences for wordpress-auto-backup.
# Production install: see scripts/install.sh.

SCRIPTS := backup-wordpress.sh $(wildcard lib/*.sh) $(wildcard scripts/*.sh)
SHELLCHECK ?= shellcheck
SHELLCHECK_OPTS ?= -S warning -x

.PHONY: help lint syntax dry-run install uninstall clean

help:
	@echo "Developer targets:"
	@echo "  lint        Run ShellCheck at 'warning' severity on every .sh"
	@echo "  syntax      bash -n every script (catches syntax errors, no runtime)"
	@echo "  dry-run     Run the tool with --dry-run --verbose (requires root)"
	@echo "  install     Run scripts/install.sh (requires root)"
	@echo "  uninstall   Remove installed paths (requires root; see docs/INSTALL.md)"
	@echo "  clean       Remove local cruft (logs, .release-notes)"

lint:
	$(SHELLCHECK) $(SHELLCHECK_OPTS) $(SCRIPTS)

syntax:
	@set -e; for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done
	@echo "Syntax OK: $(words $(SCRIPTS)) file(s)"

dry-run:
	sudo ./backup-wordpress.sh --dry-run --verbose

install:
	sudo ./scripts/install.sh

uninstall:
	sudo rm -f /etc/cron.d/wordpress-auto-backup
	sudo rm -rf /opt/wordpress-auto-backup
	sudo rm -f  /usr/local/sbin/wordpress-auto-backup
	sudo rm -rf /var/log/wordpress-auto-backup
	@echo ""
	@echo "Config at /etc/wordpress-auto-backup/ and backups at \$$BACKUP_ROOT NOT removed."
	@echo "Delete those by hand when you're sure."

clean:
	rm -f  *.log
	rm -f  .release-notes-*.md
	rm -rf tmp/ scratch/ test-output/
