#!/bin/sh
# Lancé DANS un conteneur Alpine, avec le dossier securite/acces monté sur /w.
# 1. Génère la clé privée d'alice et sa demande de certificat (CSR) :
#    CN = nom d'utilisateur (alice), O = groupe (campus-devs).
# 2. Écrit alice-csr.yaml, la CertificateSigningRequest Kubernetes valable 8 heures.
set -e
cd /w
apk add -q openssl
openssl req -new -newkey rsa:2048 -nodes -keyout alice.key -subj "/CN=alice/O=campus-devs" -out alice.csr
chmod 600 alice.key
cat > alice-csr.yaml <<FIN
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: alice
  labels:
    cree-par: securite-kubernetes
spec:
  request: $(base64 -w0 alice.csr)
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 28800
  usages:
    - client auth
FIN
echo "alice.key, alice.csr et alice-csr.yaml créés"
