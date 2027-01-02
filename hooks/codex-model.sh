#!/usr/bin/env bash
# Modelo e esforço de raciocínio do Codex usados nos reviews e nas evals (lido com `source`).
# Fixos para custo e qualidade não dependerem do padrão do CLI. Padrão: gpt-6.2-sol em medium
# (perto do gpt-6.3-astra por um quinto do preço por token). Troque por ORCHESTRA_CODEX_MODEL
# e ORCHESTRA_CODEX_EFFORT no ambiente, ou edite os padrões aqui.
codex_model="${ORCHESTRA_CODEX_MODEL:-gpt-6.2-sol}"
codex_effort="${ORCHESTRA_CODEX_EFFORT:-medium}"
