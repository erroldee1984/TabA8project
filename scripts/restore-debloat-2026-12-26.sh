#!/usr/bin/env bash
# Re-enable the 25 packages disabled on the SM-X200 on 2026-12-26.
# Usage: scripts/restore-debloat-2026-12-26.sh [PACKAGE...]   (default: all 25)
# Set ADB to use another adb binary, e.g. the Windows adb.exe from WSL.
# DiagMonAgent is not listed: it must stay enabled (see docs/test-notes/issue-5.md).
set -euo pipefail
ADB="${ADB:-adb}"

PACKAGES=(
  com.samsung.SMT.lang_de_de_f00
  com.samsung.SMT.lang_en_gb_f00
  com.samsung.SMT.lang_en_us_l03
  com.samsung.SMT.lang_es_es_f00
  com.samsung.SMT.lang_es_mx_f00
  com.samsung.SMT.lang_fr_fr_f00
  com.samsung.SMT.lang_it_it_f00
  com.samsung.SMT.lang_pt_br_f00
  com.samsung.SMT.lang_ru_ru_f00
  com.samsung.SMT
  com.samsung.android.app.appsedge
  com.samsung.android.app.taskedge
  com.samsung.android.app.clipboardedge
  com.android.bips
  com.google.android.printservice.recommendation
  com.android.dreams.basic
  com.android.dreams.phototable
  com.android.egg
  com.sec.android.autodoodle.service
  com.sec.android.app.ve.vebgm
  com.samsung.android.widget.pictureframe
  com.samsung.android.smartswitchassistant
  com.samsung.android.allshare.service.mediashare
  com.google.android.feedback
  com.samsung.android.knox.analytics.uploader
)

model=$("$ADB" shell getprop ro.product.model </dev/null | tr -d '\r')
if [[ "$model" != SM-X200 ]]; then
  echo "Expected one authorized SM-X200, found '${model:-nothing}'. Nothing changed." >&2
  exit 1
fi

(( $# )) || set -- "${PACKAGES[@]}"
failed=0
for package in "$@"; do
  "$ADB" shell pm enable --user 0 "$package" </dev/null || failed=1
done
exit "$failed"
