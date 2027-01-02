#!/usr/bin/env bash
# Modelo do Codex usado nos reviews e nas evals (lido com `source`).
# Fixo para o custo e a qualidade não dependerem do padrão do CLI; troque por
# ORCHESTRA_CODEX_MODEL no ambiente ou edite o padrão aqui.
codex_model="${ORCHESTRA_CODEX_MODEL:-gpt-6.3-astra}"
