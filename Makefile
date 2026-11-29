# DO NOT update KONG_BUILD_TOOLS manually - it's set by update.sh
# to ensure same version is used here and in the respective kong version
KONG_BUILD_TOOLS?=4.33.19

PACKAGE?=deb
BASE?=ubuntu

DOCKER_TAG_PREFIX?=kong

KONG_VERSION?=
KONG_SHA256?=

# these two flags cannot be specified in this makefile <at all> if the default
# values from the Dockerfiles are desired
#
# this way, the build-arg flag variables are empty (preventing a flag from
# being passed to docker at all) if the parent VARs are unset
ifeq ($(strip $(KONG_VERSION)),)
KONG_VERSION_FLAG:=
else
KONG_VERSION_FLAG:=--build-arg KONG_VERSION=$(KONG_VERSION)
endif

ifeq ($(strip $(KONG_SHA256)),)
KONG_SHA256_FLAG:=
else
KONG_SHA256_FLAG:=--build-arg KONG_SHA256=$(KONG_SHA256)
endif

RHEL_REGISTRY_KEY?=
RHEL_REGISTRY?=scan.connect.redhat.com
RHEL_PID?=
RHEL_REGISTRY_REPO?=$(RHEL_REGISTRY)/$(RHEL_PID)/kong

# search for "build_v2" in the invocation make goals and set tags accordingly
ifneq ($(findstring build_v2,$(MAKECMDGOALS)),)
	DOCKER_TAG?=$(DOCKER_TAG_PREFIX)-$(PACKAGE)
else
	DOCKER_TAG?=$(DOCKER_TAG_PREFIX)-$(BASE)
endif

build: ASSET_LOCATION?=ce
build:
	docker build \
		--no-cache \
		--build-arg ASSET=$(ASSET_LOCATION) \
		$(KONG_VERSION_FLAG) \
		$(KONG_SHA256_FLAG) \
		-t $(DOCKER_TAG) \
		$(BASE)/

# (yzl, 14 June 2022) Should you change this substantially, please update build_your_own_images.md.
build_v2: ASSET_LOCATION?=remote
build_v2:
	docker image inspect -f='{{.Id}}' $(DOCKER_TAG) || \
	docker build \
		--no-cache \
		--build-arg ASSET=$(ASSET_LOCATION) \
		$(KONG_VERSION_FLAG) \
		$(KONG_SHA256_FLAG) \
		-t $(DOCKER_TAG) \
		-f Dockerfile.$(PACKAGE) \
		.

.PHONY: test

test: KONG_DOCKER_TAG?=$(DOCKER_TAG)
test:
	BASE=$(BASE) ./tests/test.sh --suite "Docker-Kong test suite"

# The apip-plugins tree both APIP images copy (ADR-0011), exported as an OCI
# layout and passed to them as the `apip-plugins` build context.
APIP_PLUGINS_VERSION?=$(shell cat apip-plugins.version)
APIP_PLUGINS_OCI?=$(CURDIR)/build/apip-plugins-oci

build_apip_plugins: KONG_VERSION?=
build_apip_plugins: KONG_REPO?=veecode-gateway/kong
build_apip_plugins: KONG_RPM_URL?=
build_apip_plugins:
	rm -rf $(APIP_PLUGINS_OCI)
	docker buildx build \
		--no-cache \
		--build-arg KONG_VERSION=$(KONG_VERSION) \
		--build-arg KONG_REPO=$(KONG_REPO) \
		$(if $(KONG_RPM_URL),--build-arg KONG_RPM_URL=$(KONG_RPM_URL)) \
		--build-arg APIP_PLUGINS_VERSION=$(APIP_PLUGINS_VERSION) \
		--output type=oci,dest=$(APIP_PLUGINS_OCI),tar=false \
		-f Dockerfile.plugins.rhel10 \
		.

build_apip: KONG_VERSION?=
build_apip: KONG_REPO?=veecode-gateway/kong
build_apip: KONG_RPM_URL?=
build_apip: build_apip_plugins
	docker build \
		--no-cache \
		--build-arg KONG_VERSION=$(KONG_VERSION) \
		--build-arg KONG_REPO=$(KONG_REPO) \
		$(if $(KONG_RPM_URL),--build-arg KONG_RPM_URL=$(KONG_RPM_URL)) \
		--build-arg APIP_PLUGINS_VERSION=$(APIP_PLUGINS_VERSION) \
		--build-context apip-plugins=oci-layout://$(APIP_PLUGINS_OCI) \
		-t veecode/kong:$(KONG_VERSION) \
		-f Dockerfile.rhel10 \
		.

build_apip_distroless: KONG_VERSION?=
build_apip_distroless: KONG_REPO?=veecode-gateway/kong
build_apip_distroless: KONG_RPM_URL?=
build_apip_distroless: build_apip_plugins
	docker build \
		--no-cache \
		--build-arg KONG_VERSION=$(KONG_VERSION) \
		--build-arg KONG_REPO=$(KONG_REPO) \
		$(if $(KONG_RPM_URL),--build-arg KONG_RPM_URL=$(KONG_RPM_URL)) \
		--build-arg APIP_PLUGINS_VERSION=$(APIP_PLUGINS_VERSION) \
		--build-context apip-plugins=oci-layout://$(APIP_PLUGINS_OCI) \
		-t veecode/kong:$(KONG_VERSION)-distroless \
		-f Dockerfile.distroless.rhel10 \
		.

release-rhel: build_v2
	$(MAKE) PACKAGE=rpm build_v2
	@if \
		test -z '$(KONG_VERSION)' || \
		test -z '$(RHEL_PID)' || \
		test -z '$(RHEL_REGISTRY_KEY)' \
	; then \
		echo 'one of $$KONG_VERSION, $$RHEL_PID, $$RHEL_REGISTRY_KEY unset'; \
		exit 2; \
	fi
	@echo '$(RHEL_REGISTRY_KEY)' \
		| docker login -u unused $(RHEL_REGISTRY) --password-stdin
	docker tag $(DOCKER_TAG) $(RHEL_REGISTRY_REPO):$(KONG_VERSION)
	docker push $(RHEL_REGISTRY_REPO):$(KONG_VERSION)

