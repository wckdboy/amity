#!/bin/sh
# Determinism contract rule 2 (AGENTS.md): the life core and genome derivation use only portable
# arithmetic and no ambient time, randomness or locale. Fails listing every offending line.
set -eu
cd "$(dirname "$0")/.."
dirs="PhrenCore/Sources/PhrenCore/Life PhrenCore/Sources/PhrenCore/Origin"
pattern='(^|[^.A-Za-z0-9_])(exp|exp2|log|log2|log10|pow|sin|cos|tan|tanh|sinh|cosh|asin|acos|atan|atan2|cbrt|hypot|fma)\(|\.random\(|Date\(\)|Calendar\.|TimeZone\.|Hasher\(|UUID\(\)|SystemRandomNumberGenerator|DispatchTime|ContinuousClock'
if grep -rnE "$pattern" $dirs; then
  echo "check-portable: non-portable call in the life core (see AGENTS.md, determinism contract)" >&2
  exit 1
fi
echo "check-portable: ok"
