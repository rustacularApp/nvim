paru -S bash-completion
mkdir -p ~/.local/share/bash-completion/completions
vi ~/.local/share/bash-completion/completions/cargo
source <(CARGO_COMPLETE=bash cargo +nightly)

_orig_cargo_complete=$(complete -p cargo | sed -n 's/.*-F \([^ ]*\) .*/\1/p')

_cargo_tests_only_wrapper() {
  "$_orig_cargo_complete" "$@"

  if [[ $COMP_CWORD -ge 1 ]]; then
    local prev="${COMP_WORDS[COMP_CWORD-1]}"
    local cur="${COMP_WORDS[COMP_CWORD]}"

    # After `--test ` (unless you explicitly start typing `-`), keep only test names
    if [[ "$prev" == "--test" && "$cur" != -* ]]; then
      local filtered=()
      for item in "${COMPREPLY[@]}"; do
        [[ "$item" == -* ]] || filtered+=("$item")
      done
      COMPREPLY=("${filtered[@]}")
    fi
  fi
}

eval "$(complete -p cargo | sed "s/-F [^ ]*/-F _cargo_tests_only_wrapper/")"
