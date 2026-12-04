#!/bin/bash
set -e

# Script de build del sitio DocuCenter.
#
# IMPORTANTE: este script NO sobrescribe mkdocs.yml.
# La navegacion vive en mkdocs.yml y se edita a mano.
# Este script solo compila y copia el resultado a la raiz para GitHub Pages.

cd /home/weirdolabs/code/docucenter-public
source .venv/bin/activate

# Guardar el mkdocs.yml real: cualquier archivo .yml dentro de docs/ se
# copiaria a site/ y luego 'cp -r site/* .' lo volcaría sobre el original.
# Ese archivo DEBE eliminarse antes de copiar.
rm -f docs/mkdocs.yml docs/mkdocs.yaml

mkdocs build

# Copiar el contenido de site/ a la raiz para el despliegue en GitHub Pages.
# NO usar 'rsync --delete': borraria .github/, docs/ y .venv/.
# Excluir cualquier .yml que venga dentro de site/ para no pisar la config.
find site -mindepth 1 -maxdepth 1 ! -name '*.yml' ! -name '*.yaml' -exec cp -r {} . \;

echo "Build completado"
