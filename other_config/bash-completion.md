paru -S bash-completion
mkdir -p ~/.local/share/bash-completion/completions
vi ~/.local/share/bash-completion/completions/cargo
source <(CARGO_COMPLETE=bash cargo +nightly)
