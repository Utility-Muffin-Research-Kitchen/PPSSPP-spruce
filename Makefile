SHELL := /bin/bash
TOOLCHAIN_IMAGE ?= ghcr.io/utility-muffin-research-kitchen/xylem-toolchain:local
DOCKER ?= docker
MLP1_BUILD_PROFILE ?= perf

.DEFAULT_GOAL := help
.PHONY: help build-mlp1 package-mlp1 test-mlp1 clean

help:
	@echo "PPSSPP-spruce UMRK commands:"
	@echo "  make build-mlp1     build PPSSPP with the UMRK xylem toolchain"
	@echo "  make package-mlp1   package the MLP1 PPSSPP standalone payload"
	@echo "  make test-mlp1      verify MLP1 packaging and launch wrapper behavior"
	@echo "  make clean          remove generated package output"

build-mlp1:
	@image_id="$$( $(DOCKER) image inspect --format '{{.Id}}' "$(TOOLCHAIN_IMAGE)" )" || exit; \
	$(DOCKER) run --rm \
		-v "$(CURDIR)":/src \
		-w /src \
		-e TOOLCHAIN_IMAGE_ID="$$image_id" \
		-e WORKDIR=/src/workdir/mlp1/build \
		-e OUTPUT_DIR=/src/output/mlp1/build \
		-e PPSSPP_UNITTEST \
		-e BUILD_JOBS \
		-e FORCE_CONFIGURE \
		-e MLP1_BUILD_PROFILE="$(MLP1_BUILD_PROFILE)" \
		"$(TOOLCHAIN_IMAGE)" \
		./build-mlp1.sh

package-mlp1: build-mlp1
	MLP1_BUILD_PROFILE="$(MLP1_BUILD_PROFILE)" ./package-mlp1.sh

test-mlp1:
	python3 tests/test_mlp1_package.py

clean:
	rm -rf output
