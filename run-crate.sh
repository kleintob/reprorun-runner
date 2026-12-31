#!/bin/sh
# ---------------------------------------------------------------------------
# ReproRun crate runner v0.1.2 (profile: PROFILE.md).
#
# Reads exactly one crate that conforms to the profile from $RR_INPUT
# (default /input, read-only), checks it completely, places the named
# datasets, runs the declared command without network and writes a result
# crate to $RR_OUTPUT (default /output). It never signs: signing happens after
# the data provider's output check, outside the analysis.
#
# Exit codes: 0 ran, outputs written; 1 command failed or outputs missing;
#             2 crate refused (nothing was run).
# ---------------------------------------------------------------------------
set -eu
PROFILE_ID="https://github.com/kleintob/reprorun-runner/blob/main/PROFILE.md#v0.1"
IN=${RR_INPUT:-/input}
OUT=${RR_OUTPUT:-/output}
W=${RR_WORK:-/tmp/rr-work}
ENVIRONMENT=${RR_ENVIRONMENT:?RR_ENVIRONMENT not set}
LOG=$OUT/runner.log

mkdir -p "$OUT"
: > "$LOG"
log()  { echo "$*" | tee -a "$LOG"; }
now()  { date -u +%Y-%m-%dT%H:%M:%SZ; }
sha()  { sha256sum "$1" | cut -d' ' -f1; }
refuse() {
    log "REFUSED: $*"
    jq -n --arg r "$*" --arg t "$(now)" '{status:"refused", reason:$r, at:$t}' \
        > "$OUT/runner-status.json"
    exit 2
}
types='(."@type" | if type=="array" then . else [.] end)'

log "== ReproRun crate runner ${RR_RUNNER_VERSION:-?}, environment $ENVIRONMENT, $(now)"

# --- 1. find exactly one conforming crate ----------------------------------
found=$(find "$IN" -maxdepth 5 -name ro-crate-metadata.json -type f 2>/dev/null | sort)
crates=""
for f in $found; do
    if jq -e --arg p "$PROFILE_ID" \
        '."@graph"[] | select(."@id"=="./") | .conformsTo
         | (if type=="array" then . else [.] end) | map(."@id") | index($p) != null' \
        "$f" >/dev/null 2>&1; then
        crates="$crates $f"
    fi
done
n=$(echo $crates | wc -w)
[ "$n" -eq 1 ] || refuse "expected exactly one crate conforming to $PROFILE_ID under $IN, found $n"
META=$(echo $crates)
SRC=$(dirname "$META")
META_SHA=$(sha "$META")
log "crate: $SRC (metadata sha256 $META_SHA)"

# --- 2. copy and check every file -------------------------------------------
rm -rf "$W"; mkdir -p "$W"
cp -R "$SRC"/. "$W"/
cd "$W"
G='."@graph"'
jq -r "$G[] | select($types | index(\"File\")) | \"\\(.\"reprorun:sha256\" // \"-\") \\(.\"@id\")\"" \
    ro-crate-metadata.json > /tmp/rr-listed
[ -s /tmp/rr-listed ] || refuse "crate lists no File entities"
while read -r want path; do
    case "$path" in
        /*|*..*|*:*) refuse "file id must be a plain relative path: $path" ;;
    esac
    [ "$want" != "-" ] || refuse "no reprorun:sha256 for $path"
    [ -f "$path" ]     || refuse "listed but missing: $path"
    got=$(sha "$path")
    [ "$got" = "$want" ] || refuse "hash mismatch: $path (crate says $want, file is $got)"
done < /tmp/rr-listed
find . -type f ! -name ro-crate-metadata.json | sed 's#^\./##' | sort > /tmp/rr-present
cut -d' ' -f2- /tmp/rr-listed | sort > /tmp/rr-names
extra=$(comm -23 /tmp/rr-present /tmp/rr-names)
[ -z "$extra" ] || refuse "files present but not listed: $(echo $extra)"
log "files: $(wc -l < /tmp/rr-names) listed, all present, all hashes match, nothing extra"

# --- 3. run specification ---------------------------------------------------
MAIN=$(jq -r "$G[] | select(.\"@id\"==\"./\") | .mainEntity.\"@id\" // empty" ro-crate-metadata.json)
[ -n "$MAIN" ] || refuse "root has no mainEntity"
SPEC=$(jq -c --arg m "$MAIN" "$G[] | select(.\"@id\"==\$m)" ro-crate-metadata.json)
[ -n "$SPEC" ] || refuse "mainEntity $MAIN not described"
want_env=$(echo "$SPEC" | jq -r '."reprorun:environment" // empty')
[ "$want_env" = "$ENVIRONMENT" ] || refuse "crate asks for environment '$want_env', this runner provides '$ENVIRONMENT'"
echo "$SPEC" | jq -e '."reprorun:command" | type=="array" and length>0 and all(type=="string")' >/dev/null \
    || refuse "reprorun:command must be a non-empty array of strings"
echo "$SPEC" | jq -e '."reprorun:outputs" | type=="array" and length>0 and all(type=="string")' >/dev/null \
    || refuse "reprorun:outputs must be a non-empty array of strings"
# For the result crate (mandatory in RO-Crate 1.1). Read before the run: afterwards the
# analysis may have changed the work copy. The runner only repeats what the crate states.
LICENSE=$(jq -r "$G[] | select(.\"@id\"==\"./\") | .license
    | if type==\"object\" then .\"@id\" else . end
    | if type==\"string\" then . else \"none stated\" end" ro-crate-metadata.json)
log "run spec: $MAIN, command $(echo "$SPEC" | jq -c '."reprorun:command"')"

# --- 4. datasets: by name from the provider's area, never by path ----------
jq -c "$G[] | select(.\"@id\"!=\"./\") | select($types | index(\"Dataset\")) | select(.\"reprorun:placeAt\")" \
    ro-crate-metadata.json > /tmp/rr-datasets
: > /tmp/rr-data-read
while read -r d; do
    name=$(echo "$d" | jq -r '.name // empty')
    want=$(echo "$d" | jq -r '."reprorun:sha256" // empty')
    place=$(echo "$d" | jq -r '."reprorun:placeAt"')
    [ -n "$name" ] && [ -n "$want" ] || refuse "dataset entity needs name and reprorun:sha256"
    case "$name" in */*) refuse "dataset name must be a file name, not a path: $name" ;; esac
    case "$place" in /*|*..*) refuse "placeAt must be relative: $place" ;; esac
    src=$(find "$IN" -maxdepth 5 -type f \( -name "$name" -o -name "$name.gz" \) ! -path "$SRC/*" 2>/dev/null | sort | head -1)
    [ -n "$src" ] || refuse "dataset $name not available from the data provider"
    mkdir -p "$(dirname "$place")"
    case "$src" in
        *.gz) gzip -dc "$src" > "$place" ;;
        *)    cp "$src" "$place" ;;
    esac
    got=$(sha "$place")
    [ "$got" = "$want" ] || refuse "dataset $name: hash $got, crate expects $want"
    printf '%s\t%s\t%s\n' "$(echo "$d" | jq -r '."@id"')" "$name" "$got" >> /tmp/rr-data-read
    log "dataset: $name from $src, hash matches"
done < /tmp/rr-datasets

# --- 5. run -------------------------------------------------------------------
if curl -sS -m 5 -o /dev/null https://zenodo.org >/dev/null 2>&1; then NET=reachable; else NET=none; fi
log "network during run: $NET"
STARTED=$(now)
set --
for a in $(echo "$SPEC" | jq -r '."reprorun:command"[] | @base64'); do
    set -- "$@" "$(echo "$a" | base64 -d)"
done
rc=0
env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    HOME=/tmp LC_ALL=C LANG=C TZ=UTC "$@" > "$OUT/command.log" 2>&1 || rc=$?
ENDED=$(now)
log "command exit code: $rc"

# --- 6. outputs ---------------------------------------------------------------
: > /tmp/rr-outputs
missing=""
for p in $(echo "$SPEC" | jq -r '."reprorun:outputs"[]'); do
    case "$p" in /*|*..*) refuse "output path must be relative: $p" ;; esac
    if [ -f "$p" ]; then
        mkdir -p "$OUT/$(dirname "$p")"; cp "$p" "$OUT/$p"
        printf '%s\t%s\n' "$p" "$(sha "$p")" >> /tmp/rr-outputs
        log "output: $p $(sha "$p")"
    else
        missing="$missing $p"; log "output MISSING: $p"
    fi
done

# --- 7. result crate and manifest --------------------------------------------
files_json=$(jq -R -s 'split("\n")[:-1] | map(split(" ") | {path: .[1], sha256: .[0]})' /tmp/rr-listed)
data_json=$(jq -R -s 'split("\n")[:-1] | map(split("\t") | {id: .[0], name: .[1], sha256: .[2]})' /tmp/rr-data-read)
out_json=$(jq -R -s 'split("\n")[:-1] | map(split("\t") | {path: .[0], sha256: .[1]})' /tmp/rr-outputs)
status=ok; [ "$rc" -eq 0 ] && [ -z "$missing" ] || status=failed

# run_digest: everything that should be identical between two runs of the same
# crate on the same data, and nothing that is not (no times, no network probe).
{
    echo "profile $PROFILE_ID"
    echo "crate $META_SHA"
    echo "environment $ENVIRONMENT"
    echo "$files_json" | jq -r '.[] | "file \(.path) \(.sha256)"'
    echo "$data_json"  | jq -r '.[] | "data \(.name) \(.sha256)"'
    echo "exit $rc"
    echo "$out_json"   | jq -r '.[] | "output \(.path) \(.sha256)"'
} > "$OUT/run_digest.preimage"
RUN_DIGEST=$(sha "$OUT/run_digest.preimage")

jq -n --arg profile "$PROFILE_ID" --arg crate "$META_SHA" --arg env "$ENVIRONMENT" \
      --arg runner "${RR_RUNNER_VERSION:-?}" --arg net "$NET" --arg s "$STARTED" --arg e "$ENDED" \
      --argjson rc "$rc" --arg status "$status" --arg digest "$RUN_DIGEST" \
      --argjson files "$files_json" --argjson data "$data_json" --argjson outputs "$out_json" \
      --argjson command "$(echo "$SPEC" | jq '."reprorun:command"')" \
  '{schema:"reprorun/runner-manifest-v0.1", status:$status, run_digest:$digest,
    profile:$profile, submitted_crate_metadata_sha256:$crate,
    environment:$env, runner_version:$runner, command:$command, exit_code:$rc,
    files:$files, datasets:$data, outputs:$outputs,
    run:{network_observed:$net, started_utc:$s, ended_utc:$e},
    signed:false}' > "$OUT/runner-manifest.json"

jq -n --arg license "Licence stated by the submitted crate: $LICENSE" \
      --arg profile "$PROFILE_ID" --arg crate "$META_SHA" --arg env "$ENVIRONMENT" \
      --arg main "$MAIN" --arg s "$STARTED" --arg e "$ENDED" --arg digest "$RUN_DIGEST" \
      --argjson data "$data_json" --argjson outputs "$out_json" --arg status "$status" \
  '{"@context":["https://w3id.org/ro/crate/1.1/context",
                {"reprorun":"https://github.com/kleintob/reprorun-runner/blob/main/PROFILE.md#"}],
    "@graph":(
      [{"@id":"ro-crate-metadata.json","@type":"CreativeWork",
        "conformsTo":{"@id":"https://w3id.org/ro/crate/1.1"},"about":{"@id":"./"}},
       {"@id":"./","@type":"Dataset","name":"Result of a ReproRun crate run",
        "description":"Outputs, logs and unsigned manifest written by the ReproRun crate runner for one submitted crate.",
        "datePublished":$e,"license":$license,
        "conformsTo":[{"@id":"https://w3id.org/ro/wfrun/process/0.5"}],
        "mentions":{"@id":"#run"},
        "hasPart":([$outputs[] | {"@id":.path}] + [{"@id":"runner-manifest.json"},{"@id":"runner.log"},{"@id":"command.log"}])},
       {"@id":"#run","@type":"CreateAction","name":"ReproRun run",
        "actionStatus":(if $status=="ok" then "http://schema.org/CompletedActionStatus" else "http://schema.org/FailedActionStatus" end),
        "startTime":$s,"endTime":$e,
        "instrument":{"@id":"#submitted-crate"},
        "object":([{"@id":"#submitted-crate"}] + [$data[] | {"@id":("#data-" + .name)}]),
        "result":[$outputs[] | {"@id":.path}],
        "reprorun:environment":$env,"reprorun:run_digest":$digest},
       {"@id":"#submitted-crate","@type":"Dataset","name":"Submitted crate",
        "description":("mainEntity " + $main),"reprorun:metadataSha256":$crate,
        "conformsTo":{"@id":$profile}},
       {"@id":"runner-manifest.json","@type":"File","name":"Runner manifest (unsigned)"},
       {"@id":"runner.log","@type":"File"},{"@id":"command.log","@type":"File"}]
      + [$data[] | {"@id":("#data-" + .name),"@type":"Dataset","name":.name,"reprorun:sha256":.sha256}]
      + [$outputs[] | {"@id":.path,"@type":"File","reprorun:sha256":.sha256}])}' \
  > "$OUT/ro-crate-metadata.json"

log "run_digest: $RUN_DIGEST"
log "status: $status"
[ "$status" = ok ] && exit 0 || exit 1
