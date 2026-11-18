# Third-party IP (pinned submodules)

Agents don't edit anything under `ip/`. Each entry is a git submodule pinned to a tag.
Everything here is used unmodified; to change behaviour, wrap it in rtl/src.

| Path | Upstream | Version | Licence | Used for | Decision |
|---|---|---|---|---|---|
| ip/general-cores | https://gitlab.com/ohwr/project/general-cores | v2.3.0 | CERN-OHL-W-2.0+ (CERN and contributors) | synchronizers, edge detect, glitch filter, reset, FSM watchdog (allow-list in the decision) | D-20261029-cern-general-cores |

Notice for the TT submission: "Uses CERN OHWR general-cores v2.3.0 (CERN-OHL-W-2.0+),
unmodified, in an educational, non-commercial project."

Added 2026-11-17 (Blake). To restore it in a fresh clone: `make setup` (runs `git submodule update --init --recursive`). It was added with:
    git submodule add https://gitlab.com/ohwr/project/general-cores.git ip/general-cores
    git -C ip/general-cores checkout v2.3.0 && git add ip/general-cores .gitmodules
