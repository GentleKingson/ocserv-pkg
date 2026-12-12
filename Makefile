DIST ?= bookworm
ARCH ?= $(shell dpkg --print-architecture)
ifneq ($(filter $(DIST),bookworm trixie),)
IMAGE = debian:$(DIST)
else ifneq ($(filter $(DIST),jammy noble resolute),)
IMAGE = ubuntu:$(DIST)
else
$(error Unsupported DIST)
endif

BUILDER = ocserv-pkg:$(DIST)-$(ARCH)
OUT = $(CURDIR)/dist/$(DIST)-$(ARCH)
RUN = docker run --rm --platform linux/$(ARCH)

.PHONY: build test all check-update update clean
build:
	docker build --platform linux/$(ARCH) --build-arg IMAGE=$(IMAGE) -t $(BUILDER) .
	mkdir -p "$(OUT)"
	$(RUN) -v "$(OUT):/out" $(BUILDER)

test:
	$(RUN) -v "$(OUT):/out:ro" -v "$(CURDIR)/scripts:/scripts:ro" \
		-v "$(CURDIR)/VERSION:/VERSION:ro" $(IMAGE) bash /scripts/test.sh

all:
	set -e; for d in bookworm trixie jammy noble resolute; do \
	  for a in amd64 arm64; do $(MAKE) build test DIST=$$d ARCH=$$a; done; done

check-update:
	bash scripts/update.sh --check

update:
	bash scripts/update.sh $(VERSION)

clean:
	rm -rf dist/
