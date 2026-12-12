#!/usr/bin/env bash
# ==============================================================================
# SAFEHOOD Secret Leak Scanner
# Blocks committing .env* secret files, VITE_-exposed private keys, or literal
# API keys / tokens across staged or tracked repository files.
# ==============================================================================
set -euo pipefail

MODE="${1:-repo}"

if git rev-parse --show-toplevel >/dev/null 2>&1; then
  cd "$(git rev-parse --show-toplevel)"
  HAS_GIT=1
else
  HAS_GIT=0
fi

get_file_list() {
  if [ "$HAS_GIT" -eq 1 ]; then
    if [ "$MODE" = "--staged" ]; then
      git diff --cached --name-only --diff-filter=ACM
    else
      git ls-files
    fi
  else
    find . -maxdepth 4 -type f \
      -not -path './node_modules/*' \
      -not -path './dist/*' \
      -not -path './.git/*' \
      | sed 's|^\./||'
  fi
}

FILES="$(get_file_list)"
if [ -z "$FILES" ]; then
  echo "[SECRET SCAN] No files to scan."
  exit 0
fi

VIOLATIONS=0

# 1. Block any .env or .env.* file other than .env.example
while IFS= read -r file; do
  [ -z "$file" ] && continue
  base="$(basename "$file")"
  if [[ "$base" == ".env" || ( "$base" == .env.* && "$base" != ".env.example" ) ]]; then
    echo "[SECRET BREACH] Forbidden environment file in git scope: $file"
    VIOLATIONS=1
  fi
done <<< "$FILES"

# 2. Block dangerous VITE_ prefixes on private server secrets
FORBIDDEN_VITE_PATTERN='VITE_[A-Z0-9_]*(SERVICE_ROLE|SECRET|PRIVATE_KEY|GEMINI_API_KEY|OPENAI_API_KEY|ANTHROPIC_API_KEY|DATABASE_URL)'

# 3. Block literal high-confidence secret formats
SECRET_TOKEN_PATTERN='AIza[0-9A-Za-z_-]{35}|sk-[0-9A-Za-z]{20,}|ghp_[0-9A-Za-z]{36}|github_pat_[0-9A-Za-z_]{20,}|sb_secret_[0-9A-Za-z_-]+|-----BEGIN (RSA |EC |OPENSSH |PGP )?PRIVATE KEY-----|eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}'

while IFS= read -r file; do
  [ -z "$file" ] && continue
  [ ! -f "$file" ] && continue

  # Skip this scanner script itself (contains regex definitions) and lockfiles/binary assets
  case "$file" in
    scripts/secret-scan.sh|package-lock.json|*.png|*.jpg|*.jpeg|*.gif|*.ico|*.svg|*.woff|*.woff2)
      continue
      ;;
  esac

  if grep -nE "$FORBIDDEN_VITE_PATTERN" "$file" >/dev/null 2>&1; then
    echo "[SECRET BREACH] Private secret variable exposed with VITE_ prefix in: $file"
    VIOLATIONS=1
  fi

  if grep -nE "$SECRET_TOKEN_PATTERN" "$file" >/dev/null 2>&1; then
    echo "[SECRET BREACH] Potential literal credential detected in: $file"
    VIOLATIONS=1
  fi
done <<< "$FILES"

if [ "$VIOLATIONS" -ne 0 ]; then
  echo ""
  echo "[ABORT] Secret leak scan failed. Move secrets into .env.local (gitignored) or CI/CD Secrets."
  exit 1
fi

echo "[SECRET SCAN] Clean — zero exposed keys or forbidden .env files detected."
