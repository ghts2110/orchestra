#!/usr/bin/env bash
# Instala os comandos do repositório (.claude/commands/*.md) em ~/.claude/commands
# como symlinks, para que todo repositório rode a mesma versão (o repositório é a
# única fonte de verdade). Rode de novo após adicionar um comando; atualizar um
# existente não exige nada (o symlink aponta para o arquivo do clone).
#
# Se já existir um arquivo comum com o mesmo nome, ele é guardado como
# <nome>.md.bak antes de ser substituído.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dest="${CLAUDE_COMMANDS_DIR:-$HOME/.claude/commands}"
mkdir -p "$dest"

if [ "$(cd "$dest" && pwd -P)" = "$(cd "$repo/.claude/commands" && pwd -P)" ]; then
  echo "o destino ($dest) é o próprio .claude/commands do repositório; nada a instalar" >&2
  exit 1
fi

for src in "$repo"/.claude/commands/*.md; do
  [ -e "$src" ] || continue
  name="$(basename "$src")"
  target="$dest/$name"
  if [ -L "$target" ] && [ "$(readlink "$target")" = "$src" ]; then
    echo "ok        $name"
    continue
  fi
  if [ -d "$target" ] && [ ! -L "$target" ]; then
    echo "erro: $target é um diretório; remova ou renomeie antes de instalar" >&2
    exit 1
  fi
  if [ -e "$target" ] && [ ! -L "$target" ]; then
    bak="$target.bak"
    n=0
    while [ -e "$bak" ] || [ -L "$bak" ]; do
      n=$((n + 1))
      bak="$target.$(date +%Y%m%d%H%M%S).$n.bak"
    done
    mv "$target" "$bak"
    echo "backup    $name -> $(basename "$bak")"
  fi
  verbo="instalado"
  [ -L "$target" ] && verbo="reapontado"
  ln -sfn "$src" "$target"
  echo "$verbo $name"
done
