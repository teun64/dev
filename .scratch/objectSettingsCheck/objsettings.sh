#!/bin/bash
# Snapshot / compare the top-level settings of a custom object around a (partial) deploy.
# Why: a partial CustomObject deploy (searchLayouts, actionOverrides, list views...) resets top-level settings. 2026-12-02 it turned
# "Track Activities" off on Subscription25__Invoice__c in acc + prod and broke ~1,380 invoice emails (whatId).
# usage:  objsettings.sh snap <org> <Object__c> <label>     e.g. before / after   -> .scratch/objectSettingsCheck/snap_<org>_<Object>_<label>.txt
#         objsettings.sh diff <org> <Object__c>             compares before and after; any DIFF line = restore the setting (Setup UI) and re-check
set -e
MODE=$1; ORG=$2; OBJ=$3; LABEL=$4
DIR="$(cd "$(dirname "$0")" && pwd)"
if [ "$MODE" = "snap" ]; then
  T=$(mktemp -d); sf project retrieve start -o "$ORG" -m "CustomObject:$OBJ" --target-metadata-dir "$T" --unzip --wait 10 >/dev/null 2>&1
  F=$(find "$T" -name "$OBJ.object" | head -1); [ -z "$F" ] && { echo "retrieve failed"; exit 1; }
  python3 - "$F" > "$DIR/snap_${ORG}_${OBJ}_${LABEL}.txt" <<'PY'
import re,sys
s=open(sys.argv[1]).read()
for tag in ('fields','listViews','webLinks','actionOverrides','searchLayouts','compactLayouts','recordTypes','validationRules','sharingReasons','businessProcesses','fieldSets'):
    print('count', tag, len(re.findall(rf'<{tag}>',s)))
    s=re.sub(rf'<{tag}>.*?</{tag}>','',s,flags=re.S)
for k,v in sorted(re.findall(r'^\s{4}<(\w+)>([^<]*)</\1>',s,flags=re.M)): print(k,v)
PY
  rm -rf "$T"; echo "saved snap_${ORG}_${OBJ}_${LABEL}.txt"
else
  diff "$DIR/snap_${ORG}_${OBJ}_before.txt" "$DIR/snap_${ORG}_${OBJ}_after.txt" && echo "NO DIFFERENCE" || echo "DIFF: restore the changed settings (they are usually unintended resets), then snap again"
fi
