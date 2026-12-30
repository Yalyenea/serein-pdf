#!/bin/bash
# Tests/MathCopy/benchmark.sh [paper.pdf ...]
# Each paper's extracted source goes in a sibling directory named after its stem.
# Or pass --arxiv <directory> for the corpus downloaded by bench/latex-papers.mjs.
# Only the opt-in evaluator needs Node, npm and the pinned Textglide checkout.
set -euo pipefail
cd "$(dirname "$0")/../.."
commit=a20793e9895de9d4dfbafa06631ed73d318d9b43
export TEXTGLIDE_DIR="${TEXTGLIDE_DIR:-.tmp/textglide}"
out="${RESULT_DIR:-.tmp/math-benchmark}"
mkdir -p "$out"
if [[ ! -e "$TEXTGLIDE_DIR" ]]; then
    git init -q "$TEXTGLIDE_DIR"
    git -C "$TEXTGLIDE_DIR" fetch --depth=1 https://github.com/exezbcz/textglide.git "$commit"
    git -C "$TEXTGLIDE_DIR" checkout --detach FETCH_HEAD
fi
if [[ "$(git -C "$TEXTGLIDE_DIR" rev-parse HEAD)" != "$commit" ]]; then
    echo "Set TEXTGLIDE_DIR to a checkout of $commit" >&2
    exit 2
fi
if [[ ! -d "$TEXTGLIDE_DIR/node_modules/katex" ]]; then
    (cd "$TEXTGLIDE_DIR" && npm ci --ignore-scripts --no-audit --no-fund)
fi
if [[ "${1:-}" == "--arxiv" ]]; then
    directory="${2:?pass the directory containing the 40 arXiv papers}"
    shift 2
    files=()
    node -e 'for (const p of JSON.parse(require("node:fs").readFileSync(process.argv[1]))) console.log(p.id)' \
        "$TEXTGLIDE_DIR/bench/papers.json" >"$out/ids.txt"
    while IFS= read -r id; do
        file="$directory/$id/paper.pdf"
        if [[ ! -f "$file" || ! -d "$directory/$id/src" ]]; then
            echo "Missing $file or its src directory" >&2
            exit 2
        fi
        files+=("$file")
    done <"$out/ids.txt"
    set -- "${files[@]}" "$@"
fi
swiftc -swift-version 6 -O Features/MathCopy/*.swift Core/PDFDocument+Permissions.swift \
    Features/PDFTools/PDFFormSupport.swift Core/Localization.swift Tests/MathCopy/Benchmark.swift -o "$out/math-copy"
suite="$TEXTGLIDE_DIR/tests/latex"
fixtures=("$suite"/pdf{,-2,-3}/*.pdf "$suite"/documents/*.pdf)
"$out/math-copy" "${fixtures[@]}" >"$out/fixtures.jsonl"
"$out/math-copy" --interaction "${fixtures[@]}" "$@" >"$out/interaction.jsonl"
if [[ $# -gt 0 ]]; then
    "$out/math-copy" --native "$@" >"$out/native.jsonl"
    "$out/math-copy" "$@" >"$out/papers.jsonl"
    "$out/math-copy" --document "$@" >"$out/whole.jsonl"
else
    : >"$out/native.jsonl"
    : >"$out/papers.jsonl"
    : >"$out/whole.jsonl"
fi
node Tests/MathCopy/score.mjs "$out"
