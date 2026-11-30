#!/usr/bin/env bash
# ==============================================================================
# Atelier fil rouge du Module 5 — Vérifier et installer les prérequis du poste (Linux, macOS)
# kubectl, helm, jq, curl, Docker, l'accès au cluster de l'atelier 00,
# Trivy 0.76.2 (SHA-256 vérifiée), et l'image Docker Bench for Security 1.6.0,
# construite depuis le commit du tag v1.6.0.
# kube-bench, lui, tourne dans le cluster (image épinglée de l'exercice 1).
# Relançable. Usage (dossier de l'atelier) : bash scripts/starter/01-installer-prerequis.sh
# ==============================================================================
source "$(dirname "${BASH_SOURCE[0]}")/../../../../_commun/starter.sh"
DOCKER_BENCH_COMMIT=b7a5284ce47cfa0a23c1704d86060a8ec7c8e88b   # commit du tag v1.6.0

prerequis_base kubernetes
installer_trivy

etape "Docker Bench for Security 1.6.0 (image formation/docker-bench-security:1.6.0)"
if docker image inspect formation/docker-bench-security:1.6.0 >/dev/null 2>&1; then echo "    déjà construite"
else
  docker build -q -t formation/docker-bench-security:1.6.0 \
    "https://github.com/docker/docker-bench-security.git#$DOCKER_BENCH_COMMIT" >/dev/null \
    || erreur "construction de l'image Docker Bench impossible (accès à GitHub ?)."
  ok "construite depuis le commit $DOCKER_BENCH_COMMIT"
fi

etape "Nœuds du cluster"
kubectl get nodes
rappel_path

echo
etape "Prérequis de l'atelier fil rouge du Module 5 en place. Lance maintenant 02-preparer-environnement.sh."
