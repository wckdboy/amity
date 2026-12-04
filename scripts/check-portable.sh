#!/bin/sh
# Determinism contract rule 2 (AGENTS.md): the life core and genome derivation use only portable
# arithmetic and no ambient time, randomness or locale. Fails listing every offending line.
set -eu
cd "$(dirname "$0")/.."
dirs="PhrenCore/Sources/PhrenCore/Life PhrenCore/Sources/PhrenCore/Origin"
# Bare or module-qualified calls (exp(x), Foundation.exp (x)); methods like s.rng.unit() are fine.
math='(^|[^.A-Za-z0-9_]|(Foundation|Darwin|Glibc|Musl|CoreGraphics)\.)(exp|exp2|expm1|log|log2|log10|log1p|pow|sin|cos|tan|tanh|sinh|cosh|asin|acos|atan|atan2|cbrt|hypot|fma|erf|tgamma)[[:space:]]*\('
ambient='\.random[[:space:]]*\(|Date[[:space:]]*\(|Calendar\.|TimeZone\.|Hasher[[:space:]]*\(|UUID[[:space:]]*\(|SystemRandomNumberGenerator|DispatchTime|ContinuousClock'
set +e
grep -rnE "$math|$ambient" $dirs
status=$?
set -e
case $status in
  0) echo "check-portable: non-portable call in the life core (see AGENTS.md, determinism contract)" >&2; exit 1 ;;
  1) echo "check-portable: ok" ;;
  *) echo "check-portable: scan failed (grep exit $status)" >&2; exit 2 ;;
esac
