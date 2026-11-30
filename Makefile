.PHONY: help build test app run install cli qa qa-stop

help: ## Show this list
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-10s\033[0m %s\n", $$1, $$2}'

build: ## Compile every target
	swift build

test: ## Run the JumpCore suite
	./scripts/test.sh

app: ## Assemble a debug Jump Dev.app in build/
	./scripts/build-app.sh debug dev

run: app ## Assemble Jump Dev and launch it against your real ~/.ssh
	open "$$(cat build/last-app-path)"

install: ## Build release, install to /Applications and open it
	./scripts/build-app.sh release
	osascript -e 'tell application id "io.github.denniseilander.jump.app" to quit' 2>/dev/null || true
	@while pgrep -f "/Applications/Jump( SSH)?.app/Contents/MacOS/" >/dev/null; do sleep 0.2; done
	rm -rf /Applications/Jump.app
	ditto "build/Jump SSH.app" "/Applications/Jump SSH.app"
	open "/Applications/Jump SSH.app"

cli: ## Point /usr/local/bin/jump at the CLI inside /Applications/Jump SSH.app (asks for your password)
	osascript -e 'do shell script "if [ -e /usr/local/bin/jump ] && [ ! -L /usr/local/bin/jump ]; then mv /usr/local/bin/jump /usr/local/bin/jump-legacy; fi; ln -sfn \"/Applications/Jump SSH.app/Contents/Resources/jump\" /usr/local/bin/jump" with administrator privileges'

qa: ## Run Jump Dev against made-up fixtures in /tmp/jump-qa (Tools/qa/README.md)
	./Tools/qa/qa.sh up

qa-stop: ## Stop that run and put the dev build's settings back
	./Tools/qa/qa.sh down
