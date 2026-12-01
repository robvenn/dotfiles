#!/usr/bin/env nu

# Regenerates Nushell vendor autoload files. Run by provision.nu and after topgrade.

let vendor_dir = ($nu."data-dir" | path join "vendor" "autoload")
mkdir $vendor_dir

let integrations = [
    [name, cmd];
    [zoxide, [init nushell]]
    [mise, [activate nu]]
    [starship, [init nu]]
]

for it in $integrations {
    if (which $it.name | is-empty) {
        print $"  (ansi yellow)[WARN](ansi reset) ($it.name) not found -- skipping ($it.name).nu"
        continue
    }
    try {
        run-external $it.name ...$it.cmd | save --force ($vendor_dir | path join $"($it.name).nu")
        print $"  (ansi green)[ OK ](ansi reset) ($it.name).nu generated"
    } catch {
        print $"  (ansi yellow)[WARN](ansi reset) ($it.name) init generation failed"
    }
}
