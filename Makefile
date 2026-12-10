AGENT_IMAGE ?= seizu-e2b-sandbox:agent-dev
PROXY_IMAGE ?= seizu-e2b-sandbox:proxy-dev

.PHONY: sync test lint build-agent build-proxy check-agent check-proxy check template

sync:
	uv sync --frozen

test: sync
	uv run --frozen --no-sync pytest

lint: sync
	uv run --frozen --no-sync pre-commit run --all-files

# E2B runs linux/amd64.
build-agent:
	docker buildx build --load --platform linux/amd64 --target agent --tag $(AGENT_IMAGE) .

build-proxy:
	docker buildx build --load --platform linux/amd64 --target proxy --tag $(PROXY_IMAGE) .

check-agent: build-agent
	scripts/check-image.sh $(AGENT_IMAGE)

check-proxy: build-proxy
	scripts/check-image.sh $(PROXY_IMAGE)

check: check-agent check-proxy

# Builds an E2B template, in the team E2B_API_KEY belongs to, from a published
# image named by digest, and checks it in a sandbox:
#     make template TARGET=agent IMAGE=ghcr.io/mappedsky/seizu-e2b-sandbox-image-agent@sha256:... TAG=0.1.0
template: sync
	uv run --frozen --no-sync scripts/build_template.py --target "$(TARGET)" --image "$(IMAGE)" \
		$(if $(NAME),--name "$(NAME)") $(if $(TAG),--tag "$(TAG)")
