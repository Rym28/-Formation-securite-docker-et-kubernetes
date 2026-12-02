#!/bin/bash
# Exécuté sur k8s-control par le starter (pod de débogage du nœud, chroot /host).
# Active l'audit de l'API server avec la politique de l'atelier 10 (insérée par le starter dans le bloc « cat > policy.yaml » ci-dessous).
# Sans effet si l'audit est déjà actif. Le manifest est préparé à part, puis copié d'un coup.
set -e
M=/etc/kubernetes/manifests/kube-apiserver.yaml
if grep -q audit-policy-file "$M"; then echo "audit déjà actif"; exit 0; fi
mkdir -p /etc/kubernetes/audit /var/log/kubernetes/audit
cat > /etc/kubernetes/audit/policy.yaml <<'FINPOLITIQUE'
@POLITIQUE@
FINPOLITIQUE
test -f /root/kube-apiserver.yaml.avant-audit || cp "$M" /root/kube-apiserver.yaml.avant-audit
cp "$M" /tmp/kube-apiserver.yaml
sed -i '/^    - kube-apiserver$/a\    - --audit-policy-file=/etc/kubernetes/audit/policy.yaml\n    - --audit-log-path=/var/log/kubernetes/audit/audit.log\n    - --audit-log-maxage=7\n    - --audit-log-maxbackup=3\n    - --audit-log-maxsize=50' /tmp/kube-apiserver.yaml
sed -i '/^    volumeMounts:$/a\    - mountPath: /etc/kubernetes/audit\n      name: audit-policy\n      readOnly: true\n    - mountPath: /var/log/kubernetes/audit\n      name: audit-log' /tmp/kube-apiserver.yaml
sed -i '/^  volumes:$/a\  - hostPath:\n      path: /etc/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-policy\n  - hostPath:\n      path: /var/log/kubernetes/audit\n      type: DirectoryOrCreate\n    name: audit-log' /tmp/kube-apiserver.yaml
[ "$(grep -c audit /tmp/kube-apiserver.yaml)" -ge 9 ] || { echo "ERREUR : manifest modifié incomplet, rien n'est appliqué"; exit 1; }
cp /tmp/kube-apiserver.yaml "$M"
echo "audit activé : l'API server redémarre"
