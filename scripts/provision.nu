#!/usr/bin/env nu

# ── Helpers ───────────────────────────────────────────────────────────────────

def info [msg: string] { print $"  (ansi blue)[ .. ](ansi reset) ($msg)" }
def success [msg: string] { print $"  (ansi green)[ OK ](ansi reset) ($msg)" }
def warn [msg: string] { print $"  (ansi yellow)[WARN](ansi reset) ($msg)" }

def has-command [name: string] {
    (which $name | is-not-empty)
}

# ── Setup ─────────────────────────────────────────────────────────────────────

let dotfiles_dir = ($nu."home-dir" | path join "dotfiles")
let os = $nu."os-info".name

print ""
print $"==> Provisioning \(($os))"

# ── CLI Tools ─────────────────────────────────────────────────────────────────

print ""
print "==> CLI Tools"

if $os == "windows" {
    # update apps even while running (e.g. nu, when topgrade runs from nu): each version has its own dir
    ^scoop config ignore_running_processes true

    let scoopfile = ($dotfiles_dir | path join "scoopfile.json")
    if ($scoopfile | path exists) {
        info "Importing scoop packages..."
        try {
            ^scoop import $scoopfile
            success "Scoop packages imported"
        } catch {
            warn "scoop import failed -- some packages may need manual install"
        }
    } else {
        warn "scoopfile.json not found -- skipping scoop import"
    }
} else if $os == "macos" {
    let brewfile = ($dotfiles_dir | path join "Brewfile")
    if ($brewfile | path exists) {
        info "Installing Homebrew packages..."
        try {
            ^brew bundle --file $brewfile
            success "Homebrew packages installed"
        } catch {
            warn "brew bundle failed -- some packages may need manual install"
        }
    } else {
        warn "Brewfile not found -- skipping brew bundle"
    }
}

# ── GUI Apps ──────────────────────────────────────────────────────────────────
# macOS installs these as casks via `brew bundle` above; Windows uses winget.

if $os == "windows" {
    print ""
    print "==> GUI Apps"

    let wingetfile = ($dotfiles_dir | path join "wingetfile.json")
    if (has-command "winget") and ($wingetfile | path exists) {
        info "Importing winget packages..."
        try {
            ^winget import --import-file $wingetfile --accept-package-agreements --accept-source-agreements --ignore-unavailable --no-upgrade
            success "winget packages imported"
        } catch {
            warn "winget import failed -- some GUI apps may need manual install"
        }
    } else {
        warn "winget or wingetfile.json not found -- skipping winget import"
    }

    # topgrade's `winget upgrade --all` fails on these without admin.
    # Claude updates itself; WSL is updated by topgrade's wsl_update step.
    if (has-command "winget") {
        for id in ["Anthropic.Claude", "Microsoft.WSL"] {
            try { ^winget pin add --id $id --force | ignore; success $"winget pin: ($id)" } catch { warn $"winget pin failed: ($id)" }
        }
    }

    # Fork ships no CLI; shim its version-stable `current` junction into ~/.local/bin.
    let local_bin = ($nu."home-dir" | path join ".local" "bin")
    mkdir $local_bin
    '@"%LOCALAPPDATA%\Fork\current\Fork.exe" %*' | save --force ($local_bin | path join "fork.cmd")
    success "Fork CLI shim written to ~/.local/bin/fork.cmd"
}

# ── Rustup ────────────────────────────────────────────────────────────────────

print ""
print "==> Rust Toolchain"

if (has-command "rustup") {
    success "rustup already installed"
} else {
    info "Installing rustup..."
    try {
        if $os == "windows" {
            let installer = ($nu."home-dir" | path join "rustup-init.exe")
            http get "https://win.rustup.rs" | save -f $installer
            ^$installer -y --default-toolchain stable
            rm $installer
        } else {
            # zprofile sources ~/.cargo/env; stop rustup appending it to the linked shell files.
            ^bash -c "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain stable"
        }
        success "rustup installed"
    } catch {
        warn "rustup installation failed"
    }
}

# Make cargo available for the rest of this script
$env.PATH = ($env.PATH | prepend ($nu."home-dir" | path join ".cargo" "bin"))

if (has-command "rustup") {
    info "Ensuring stable toolchain + rust-analyzer..."
    try {
        ^rustup default stable
        ^rustup component add rust-analyzer
        success "Rust stable + rust-analyzer configured"
    } catch {
        warn "rustup component setup failed"
    }
}

# ── Cargo Tools ───────────────────────────────────────────────────────────────

print ""
print "==> Cargo Tools"

if (has-command "cargo") {
    if not (has-command "cargo-binstall") {
        info "Installing cargo-binstall..."
        try {
            ^cargo install cargo-binstall
            success "cargo-binstall installed"
        } catch {
            warn "cargo-binstall installation failed"
        }
    } else {
        success "cargo-binstall already installed"
    }

    if (has-command "cargo-binstall") {
        info "Installing cargo-update via binstall..."
        try {
            ^cargo binstall -y cargo-update
            success "cargo-update installed"
        } catch {
            warn "cargo-update installation failed"
        }
    }
} else {
    warn "cargo not found -- skipping cargo tools"
}

# ── mise ──────────────────────────────────────────────────────────────────────

print ""
print "==> mise"

if (has-command "mise") {
    info "Running mise install..."
    try {
        ^mise install
        success "mise runtimes installed"
    } catch {
        warn "mise install failed"
    }
} else {
    warn "mise not found -- skipping runtime installation"
}

# ── Python (uv) ───────────────────────────────────────────────────────────────
# CPython, exposed as `python` and `python3` in `uv python dir --bin`.
# Without a version, uv is satisfied by any installed Python, so pin the minor here
# and bump it by hand. `uv python upgrade` picks up patch releases.
let python_version = "3.15"

print ""
print "==> Python"

if (has-command "uv") {
    if $os == "windows" {
        # Scoop's uv sets UV_* folders as user env vars, which only new processes see.
        # Load them so this install lands where later shells and topgrade look.
        load-env (registry query --hkcu Environment | where name =~ '^UV_' | reduce -f {} {|it, acc| $acc | insert $it.name $it.value })
    }

    info $"Installing Python ($python_version) with uv..."
    try {
        ^uv python install $python_version --default --preview-features python-install-default
        success "Python installed"
    } catch {
        warn "uv python install failed"
    }

    let python_bin = (^uv python dir --bin | str trim)
    if $os == "windows" {
        # Scoop does not put its Python shim folder on PATH. Prepend it if missing,
        # so it wins over the WindowsApps Store stubs.
        with-env { PYTHON_BIN: $python_bin } {
            ^powershell -NoProfile -Command '
                $p = @([Environment]::GetEnvironmentVariable("Path", "User") -split ";" | Where-Object { $_ })
                if ($p -notcontains $env:PYTHON_BIN) {
                    [Environment]::SetEnvironmentVariable("Path", ((@($env:PYTHON_BIN) + $p) -join ";"), "User")
                }'
        }
    }
    success $"python, python3 in ($python_bin)"
} else {
    warn "uv not found -- skipping Python installation"
}

# ── Vendor Autoload (Shell Integrations) ──────────────────────────────────────

print ""
print "==> Shell Integrations (vendor autoload)"

^$nu.current-exe ($dotfiles_dir | path join "scripts" "shell-integrations.nu")

# ── GitHub ────────────────────────────────────────────────────────────────────

print ""
print "==> GitHub"

if not (has-command "gh") {
    warn "gh not found -- skipping GitHub login"
} else if ((do { ^gh auth status } | complete).exit_code == 0) {
    success "gh already authenticated"
} else if not (is-terminal --stdin) {
    warn "No terminal -- run `gh auth login` later"
} else {
    info "Logging in to GitHub. Pick SSH, then upload or generate a key..."
    try {
        ^gh auth login --hostname github.com --git-protocol ssh --web --scopes admin:ssh_signing_key
        success "gh authenticated"

        let signing_key = ((do { ^git config --global --includes user.signingKey } | complete).stdout | str trim | path expand)
        if ($signing_key | path exists) {
            try {
                ^gh ssh-key add $signing_key --type signing --title $"(sys host | get hostname) signing"
                success "Signing key uploaded"
            } catch {
                warn "Signing key upload failed -- it may already be on GitHub"
            }
        } else {
            warn $"Signing key ($signing_key) not found -- fix default_signing_key in .dotter/local.toml"
        }
    } catch {
        warn "gh auth login failed -- run it later"
    }
}

# Bootstrap clones over HTTPS (no SSH key yet); switch now that gh set one up.
let remote = ((do { ^git -C $dotfiles_dir remote get-url origin } | complete).stdout | str trim)
if ($remote | str starts-with "https://github.com/") and (has-command "gh") and ((do { ^gh auth status } | complete).exit_code == 0) {
    ^git -C $dotfiles_dir remote set-url origin ($remote | str replace "https://github.com/" "git@github.com:")
    success "dotfiles remote switched to SSH"
}

# ── Summary ───────────────────────────────────────────────────────────────────

print ""
print "==> Provisioning complete"
print "  Restart your terminal to load Nushell config."
print ""
