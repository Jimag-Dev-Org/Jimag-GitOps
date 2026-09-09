# Jimag-GitOps — credential-free verification harness.
#
# `make validate` is the gate every manifest change must pass before commit:
# every overlay is rendered with kustomize and schema-checked with kubeconform.
# No cluster and no credentials required.

SHELL := /usr/bin/env bash

# Kubernetes version the manifests are validated against. Keep in step with the
# EKS kubernetes_version in Jimag-Infrastructure.
K8S_VERSION ?= 1.33.0

# CRD schemas kubeconform cannot know about (ArgoCD, Prometheus Operator,
# External Secrets, cert-manager, Argo Rollouts) come from the community catalogue.
SCHEMA_CATALOGUE := https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json

KUBECONFORM_FLAGS := -strict -summary \
	-kubernetes-version $(K8S_VERSION) \
	-schema-location default \
	-schema-location '$(SCHEMA_CATALOGUE)'

# Every directory holding a kustomization.yaml is a renderable target.
OVERLAYS := $(shell find apps envs -name kustomization.yaml -not -path '*/.git/*' -exec dirname {} \; 2>/dev/null | sort)

.DEFAULT_GOAL := help
.PHONY: help validate render build conform tools overlays clean

help:
	@echo "Jimag-GitOps — manifests validated against Kubernetes $(K8S_VERSION)"
	@echo ""
	@echo "  make validate   Render every overlay and schema-check it (the gate)"
	@echo "  make build      Render every overlay to build/ for inspection"
	@echo "  make overlays   List discovered overlays"
	@echo "  make tools      Verify required tooling is installed"
	@echo ""
	@echo "No cluster or credentials required."

tools:
	@fail=0; \
	for t in kustomize kubeconform; do \
	  if command -v $$t >/dev/null 2>&1; then printf "  ok      %s\n" "$$t"; \
	  else printf "  MISSING %s\n" "$$t"; fail=1; fi; \
	done; exit $$fail

overlays:
	@for o in $(OVERLAYS); do echo "  $$o"; done

# Two distinct failure modes, reported separately: a kustomize build that cannot
# render at all, and a rendered manifest the API server would reject.
validate:
	@echo "==> kustomize build + kubeconform (k8s $(K8S_VERSION))"
	@rc=0; \
	for o in $(OVERLAYS); do \
	  out=$$(kustomize build $$o 2>&1); \
	  if [ $$? -ne 0 ]; then \
	    printf "  RENDER FAIL  %s\n" "$$o"; echo "$$out" | sed 's/^/               /'; rc=1; continue; \
	  fi; \
	  if res=$$(echo "$$out" | kubeconform $(KUBECONFORM_FLAGS) 2>&1); then \
	    printf "  ok           %s  (%s)\n" "$$o" "$$(echo "$$res" | tr -d '\n')"; \
	  else \
	    printf "  SCHEMA FAIL  %s\n" "$$o"; echo "$$res" | sed 's/^/               /'; rc=1; \
	  fi; \
	done; \
	exit $$rc

build:
	@rm -rf build && mkdir -p build
	@for o in $(OVERLAYS); do \
	  dest=build/$$(echo $$o | tr '/' '_').yaml; \
	  kustomize build $$o > $$dest 2>/dev/null && printf "  %s\n" "$$dest"; \
	done

clean:
	@rm -rf build
