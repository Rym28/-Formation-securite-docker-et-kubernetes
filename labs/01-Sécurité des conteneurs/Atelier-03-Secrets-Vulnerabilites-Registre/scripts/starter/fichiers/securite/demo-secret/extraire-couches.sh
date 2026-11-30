#!/bin/sh
# Lancé DANS un conteneur Alpine, avec le dossier demo-secret monté sur /d.
# Ouvre l'image sauvegardée (fuite.tar), puis cherche le fichier « supprimé »
# app/config-demo.env dans chacune de ses couches.
set -e
cd /d
rm -rf couches && mkdir couches
# Une image sauvegardée est une archive de couches (elles-mêmes des archives)
tar -xf fuite.tar -C couches
for couche in couches/blobs/sha256/*; do
  # La couche contient-elle le fichier ? Si oui, on affiche son contenu
  if tar -tf "$couche" 2>/dev/null | grep -q '^app/config-demo.env$'; then
    echo "Fichier trouvé dans la couche $(basename "$couche") :"
    tar -xOf "$couche" app/config-demo.env
  fi
done
rm -rf couches
