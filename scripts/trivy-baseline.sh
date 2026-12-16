#!/bin/bash
# Prints a .trivyignore.yaml for an app repo: every high or critical
# vulnerability with a fix that Trivy finds in its lock files, each scoped to the
# package versions that have it, with a statement and an expiry date three
# months out. It's the list a repo starts the Security check with
# (docs/APP-REPOS.md, "Security check").
#
#   scripts/trivy-baseline.sh <app repo> [trivy flags] > <app repo>/.trivyignore.yaml
#
# Pass the same extra flags as the repo's `make audit` (dx.server: --skip-dirs
# rawgraphs-charts). Uses trivy if it's installed, otherwise the image the app
# repos' Makefiles pin.
set -euo pipefail

[ $# -ge 1 ] || { sed -n '8p' "$0" | sed 's/^# *//' >&2; exit 2; }
repo=$(cd "$1" && pwd)
shift
image=ghcr.io/aquasecurity/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36
command -v jq >/dev/null || { echo "This script needs jq." >&2; exit 1; }

flags=(fs --quiet --scanners vuln --severity HIGH,CRITICAL --ignore-unfixed --format json "$@" .)
if command -v trivy >/dev/null; then
  report=$(cd "$repo" && trivy "${flags[@]}")
else
  report=$(docker run --rm -v "$repo:/src:ro" -w /src -v trivy-cache:/root/.cache/trivy "$image" "${flags[@]}")
fi

# Trivy also checks a Node project itself as a package, so a project named
# like a package on npm (the Strapi starter's "strapi" 0.1.0) gets that
# package's advisories. Those entries say so, and don't expire.
self=""
[ -f "$repo/package.json" ] && self=$(jq -r '"\(.name)@\(.version)"' "$repo/package.json")

jq -r --arg self "$self" '
  (now | strftime("%Y-%m-%d")) as $today
  | (now | gmtime | .[1] += 3 | mktime | strftime("%Y-%m-%d")) as $expiry
  | [.Results[]? | .Vulnerabilities[]?]
  | group_by(.VulnerabilityID)
  | sort_by((.[0].PkgName | ascii_downcase), .[0].VulnerabilityID)
  | "# Known high and critical vulnerabilities that the Security check",
    "# (.github/workflows/security.yaml) and `make audit` let through, so that they",
    "# fail only on new ones. Each entry covers one advisory in the exact package",
    "# versions listed, and stops applying on its expiry date. By then, upgrade the",
    "# package and delete the entry, or, if it can'"'"'t be upgraded yet, say why in",
    "# its statement and give it a new date.",
    "# Format: https://trivy.dev/latest/docs/configuration/filtering/#trivyignoreyaml",
    "",
    if length == 0 then "vulnerabilities: []" else "vulnerabilities:" end,
    (.[]
      | (unique_by(.PkgName, .InstalledVersion) | sort_by(.PkgName, .InstalledVersion)) as $pkgs
      | ($pkgs[0].Severity | .[0:1] + (.[1:] | ascii_downcase)) as $severity
      | "\([$pkgs[].PkgName] | unique | join(" and ")) \([$pkgs[].InstalledVersion] | join(", ")), fixed in \([$pkgs[].FixedVersion] | unique | join("; "))" as $what
      | ([$pkgs[] | "\(.PkgName)@\(.InstalledVersion)"] == [$self]) as $is_self
      | "  - id: \(.[0].VulnerabilityID)",
        "    purls:",
        ([.[].PkgIdentifier.PURL] | unique[] | "      - \(tojson)"),
        if $is_self then
          "    statement: \("Not a dependency: this repo'"'"'s own package.json is named \($pkgs[0].PkgName) \($pkgs[0].InstalledVersion), and Trivy takes it for the npm package of that name." | tojson)"
        else
          "    statement: \("\($severity): \($what). In the lock file on \($today); waiting for the upgrade." | tojson)",
          "    expired_at: \($expiry)"
        end)
' <<<"$report"
