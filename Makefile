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
# components/ is excluded: a Component that carries only patches has nothing to
# render on its own, by design. They are validated through the overlays that
# include them.
OVERLAYS := $(shell find apps envs projects -name kustomization.yaml -not -path '*/.git/*' -not -path '*/components/*' -exec dirname {} \; 2>/dev/null | sort)

.DEFAULT_GOAL := help
.PHONY: help validate rules orphans render build conform tools overlays clean

help:
	@echo "Jimag-GitOps — manifests validated against Kubernetes $(K8S_VERSION)"
	@echo ""
	@echo "  make validate   Render every overlay and schema-check it (the gate)"
	@echo "  make build      Render every overlay to build/ for inspection"
	@echo "  make rules      Check PromQL expressions with promtool"
	@echo "  make orphans    Find manifests that exist but are never referenced"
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
# kubeconform validates the SHAPE of a PrometheusRule. It cannot tell whether
# the PromQL inside it parses -- a typo in an expression is a valid string and a
# broken alert. promtool is the only thing that catches that before the cluster.
rules:
	@echo "==> promtool check rules"
	@command -v promtool >/dev/null 2>&1 || { echo "  promtool not installed (brew install prometheus)"; exit 1; }
	@rc=0; found=0; \
	for f in $$(grep -rl 'kind: PrometheusRule' apps platform envs 2>/dev/null | sort); do \
	  found=1; \
	  tmp=$$(mktemp); \
	  yq '.spec' "$$f" > "$$tmp"; \
	  if out=$$(promtool check rules "$$tmp" 2>&1); then \
	    printf "  ok      %-62s %s\n" "$$f" "$$(echo "$$out" | grep -o '[0-9]* rules found')"; \
	  else \
	    printf "  FAIL    %s\n" "$$f"; echo "$$out" | sed 's/^/            /'; rc=1; \
	  fi; \
	  rm -f "$$tmp"; \
	done; \
	if [ $$found -eq 0 ]; then echo "  no PrometheusRule files found"; fi; \
	exit $$rc

# Two silent failure modes, both of which leave a file in Git that never
# reaches the cluster and produce no error anywhere:
#
#   1. a manifest no kustomization lists
#   2. a Helm values.yaml no Application references in valueFiles
orphans:
	@echo "==> unreferenced manifests"
	@rc=0; \
	for dir in $$(find envs apps platform projects -name kustomization.yaml -exec dirname {} \; | sort); do \
	  for f in $$(find "$$dir" -maxdepth 2 -name '*.yaml' -not -name 'kustomization.yaml' -not -name 'values.yaml' | sed "s|^$$dir/||" | sort); do \
	    grep -q "$$(basename $$f)" "$$dir/kustomization.yaml" || { \
	      printf "  ORPHAN  %s\n          not listed in %s\n" "$$dir/$$f" "$$dir/kustomization.yaml"; rc=1; }; \
	  done; \
	done; \
	for v in $$(find platform -name values.yaml | sort); do \
	  grep -rq "$$v" envs --include='*.yaml' || { \
	    printf "  ORPHAN  %s\n          no Application references it in valueFiles\n" "$$v"; rc=1; }; \
	done; \
	[ $$rc -eq 0 ] && echo "  ok      every manifest and values file is referenced"; \
	exit $$rc

validate: rules orphans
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
