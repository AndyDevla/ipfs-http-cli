#!/bin/bash

# Shared UI palette; copied from IPFS Manager CLI.
ui_theme_init() {
  UI_RESET=$'\033[0m'
  UI_TITLE=$'\033[1;37;44m'
  UI_ACCENT=$'\033[1;36m'
  UI_SELECTED=$'\033[1;30;46m'
  UI_FILE_SIZE=$'\033[33m'
  UI_MUTED=$'\033[90m'
  UI_SUCCESS=$'\033[1;32m'
  UI_WARNING=$'\033[1;33m'
  UI_ERROR=$'\033[1;31m'
  UI_DANGER_SELECTED=$'\033[1;37;41m'
  if [[ -n "${NO_COLOR:-}" ]]; then
    UI_TITLE=""; UI_ACCENT=""; UI_MUTED=""; UI_FILE_SIZE=""
    UI_SUCCESS=""; UI_WARNING=""; UI_ERROR=""
    UI_SELECTED=$'\033[7m'; UI_DANGER_SELECTED="$UI_SELECTED"
  fi
}
ui_is_yes() { [[ "${1:-}" =~ ^[Yy]$ ]]; }
ui_theme_init
