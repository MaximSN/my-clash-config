#!/bin/sh

EXPECTED_VERSION="1.9.5beta4"

fail() {
    echo "ERROR: $*" >&2
    exit 1
}

if [ -z "${CRASHDIR:-}" ]; then
    CRASHDIR="$(sed -n 's/^[[:space:]]*export[[:space:]]\{1,\}CRASHDIR="\([^"]*\)".*/\1/p' /etc/profile 2>/dev/null | tail -n 1)"
fi

[ -n "$CRASHDIR" ] || fail "Could not detect ShellCrash installation directory. Set CRASHDIR or check /etc/profile."
case "$CRASHDIR" in
    /*) ;;
    *) fail "CRASHDIR must be an absolute path: $CRASHDIR" ;;
esac
while [ "${CRASHDIR%/}" != "$CRASHDIR" ]; do
    CRASHDIR="${CRASHDIR%/}"
done

VERSION_FILE="$CRASHDIR/version"
[ -f "$VERSION_FILE" ] || fail "Version file not found: $VERSION_FILE"
INSTALLED_VERSION="$(cat "$VERSION_FILE" 2>/dev/null)"
[ "$INSTALLED_VERSION" = "$EXPECTED_VERSION" ] || fail "This installer supports ShellCrash $EXPECTED_VERSION only. Detected: ${INSTALLED_VERSION:-unknown}"

MODIFY="$CRASHDIR/starts/clash_modify.sh"
CHECK="$CRASHDIR/starts/clash_check.sh"
BFSTART="$CRASHDIR/starts/bfstart.sh"
EN="$CRASHDIR/lang/en/dns.lang"
CHS="$CRASHDIR/lang/chs/dns.lang"
RU_FUNC="$CRASHDIR/starts/check_geo_ru.sh"

for file in "$MODIFY" "$CHECK" "$BFSTART" "$EN" "$CHS"; do
    [ -f "$file" ] || fail "Required file not found: $file"
done

grep -qF 'rule-set:cn' "$MODIFY" || grep -qF 'rule-set:ru' "$MODIFY" || fail "Unexpected DNS rules in clash_modify.sh"
grep -qF 'cn:' "$MODIFY" || grep -qF 'ru:' "$MODIFY" || fail "Provider key not found in clash_modify.sh"
grep -qF 'cn.mrs' "$MODIFY" || grep -qF 'category-ru.mrs' "$MODIFY" || fail "GeoSite provider path not found in clash_modify.sh"
grep -qF 'check_geo ruleset/cn.mrs' "$CHECK" || grep -qF 'check_geo_ru' "$CHECK" || fail "GeoSite preload line not found in clash_check.sh"
grep -qF 'starts/check_geo.sh' "$BFSTART" || grep -qF 'starts/check_geo_ru.sh' "$BFSTART" || fail "Geo helper include not found in bfstart.sh"
grep -qF 'CN domains use DIRECT-DNS' "$EN" || grep -qF 'RU domains use DIRECT-DNS' "$EN" || fail "English DNS descriptions not found"
grep -qF 'CN域名DIRECT-DNS' "$CHS" || grep -qF 'RU域名DIRECT-DNS' "$CHS" || fail "Chinese DNS descriptions not found"

if [ -e "$RU_FUNC" ]; then
    grep -qF 'check_geo_ru() {' "$RU_FUNC" || fail "Existing check_geo_ru.sh has an unexpected format; refusing to overwrite it"
fi

unset BINDIR TMPDIR
DIRECTORIES_FILE="$CRASHDIR/configs/directories.env"
if [ -f "$DIRECTORIES_FILE" ]; then
    . "$DIRECTORIES_FILE" || fail "Could not load $DIRECTORIES_FILE"
fi
[ -n "${TMPDIR:-}" ] || TMPDIR="/tmp/ShellCrash"
[ -n "${BINDIR:-}" ] || BINDIR="$CRASHDIR"

case "$TMPDIR" in
    /*) ;;
    *) fail "TMPDIR must be an absolute path: $TMPDIR" ;;
esac
case "$BINDIR" in
    /*) ;;
    *) fail "BINDIR must be an absolute path: $BINDIR" ;;
esac

BACKUP_SUFFIX=".bak-ru-dns-1.9.5beta4"
for file in "$MODIFY" "$CHECK" "$BFSTART" "$EN" "$CHS"; do
    [ -e "${file}${BACKUP_SUFFIX}" ] && fail "Backup already exists: ${file}${BACKUP_SUFFIX}"
done

for file in "$MODIFY" "$CHECK" "$BFSTART" "$EN" "$CHS"; do
    cp -p "$file" "${file}${BACKUP_SUFFIX}" || fail "Could not back up $file"
done

if [ ! -e "$RU_FUNC" ]; then
    cat > "$RU_FUNC" <<'FUNC'
check_geo_ru() {
    mkdir -p "$BINDIR/ruleset" || return 1
    [ -s "$BINDIR/ruleset/category-ru.mrs" ] && return 0
    if [ -s "$CRASHDIR/ruleset/category-ru.mrs" ]; then
        mv "$CRASHDIR/ruleset/category-ru.mrs" "$BINDIR/ruleset/category-ru.mrs"
    else
        logger "category-ru.mrs file not found, downloading!" 33
        curl -L --fail --silent --show-error "https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ru.mrs" -o "$BINDIR/ruleset/category-ru.mrs"
        [ "$?" = "0" ] && [ -s "$BINDIR/ruleset/category-ru.mrs" ] || {
            rm -f "$BINDIR/ruleset/category-ru.mrs"
            logger "category-ru.mrs download failed!" 31
            return 1
        }
    fi
}
FUNC
    [ "$?" = "0" ] || fail "Could not create check_geo_ru.sh"
fi

sed -i \\
    -e 's/rule-set:cn/rule-set:ru/g' \\
    -e 's/\${space}cn:/\${space}ru:/' \\
    -e 's#./ruleset/cn.mrs#./ruleset/category-ru.mrs#g' \\
    -e 's#https://testingcf.jsdelivr.net/gh/juewuy/ShellCrash@update/bin/geodata/mrs_geosite_cn.mrs#https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/meta/geo/geosite/category-ru.mrs#g' \\
    "$MODIFY" || fail "Could not update clash_modify.sh"

sed -i '/rule-providers.yaml/s/cn:/ru:/' "$MODIFY" || fail "Could not update provider key in clash_modify.sh"

sed -i '/预下载cn\.mrs数据库/c\    #Pre-download Russian geosite database' "$CHECK" || fail "Could not update clash_check.sh comment"
sed -i '/check_geo ruleset\/cn\.mrs/c\    { [ "$dns_mod" = "mix" ] || [ "$dns_mod" = "route" ]; } \&\& ! grep -Eq '\''^[[:space:]]*ru:'\'' "$CRASHDIR"/yamls/*.yaml \&\& check_geo_ru' "$CHECK" || fail "Could not update clash_check.sh"

if ! grep -qF '[ ! -d "$TMPDIR"/ruleset ] && mkdir -p "$TMPDIR"/ruleset' "$BFSTART"; then
    grep -qF '[ ! -d "$TMPDIR" ] && mkdir -p "$TMPDIR"' "$BFSTART" || fail "TMPDIR initialization line not found in bfstart.sh"
    sed -i '/\[ ! -d "\$TMPDIR" \] \&\& mkdir -p "\$TMPDIR"/a\    [ ! -d "$TMPDIR"/ruleset ] \&\& mkdir -p "$TMPDIR"/ruleset' "$BFSTART" || fail "Could not create ruleset directory in bfstart.sh"
fi

if ! grep -qF '. "$CRASHDIR"/starts/check_geo_ru.sh' "$BFSTART"; then
    sed -i '/starts\/check_geo\.sh/a . "$CRASHDIR"/starts/check_geo_ru.sh' "$BFSTART" || fail "Could not update bfstart.sh"
fi

mkdir -p "$TMPDIR/ruleset" "$BINDIR/ruleset" || fail "Could not create ruleset directories"
RULESET_DIR="$BINDIR/ruleset"
if [ "$RULESET_DIR" != "$TMPDIR/ruleset" ]; then
    for name in ads category-ads category-ai category-ru discord-voice discord onedrive openai ru-blocked rutracker telegram-ips telegram whatsapp youtube; do
        ln -sfn "$TMPDIR/ruleset/$name.mrs" "$RULESET_DIR/$name.mrs" || fail "Could not create ruleset link: $name.mrs"
    done
fi

sed -i 's/CN domains use DIRECT-DNS/RU domains use DIRECT-DNS/g' "$EN" || fail "Could not update English DNS descriptions"
sed -i 's/CN域名DIRECT-DNS/RU域名DIRECT-DNS/g' "$CHS" || fail "Could not update Chinese DNS descriptions"

for file in "$MODIFY" "$CHECK" "$BFSTART" "$RU_FUNC"; do
    sh -n "$file" || fail "Shell syntax check failed: $file"
done

echo "ShellCrash $EXPECTED_VERSION: Russian DNS rules installed."
echo "CRASHDIR=$CRASHDIR"
echo "BINDIR=$BINDIR"
echo "TMPDIR=$TMPDIR"
echo "Backups created with suffix: $BACKUP_SUFFIX"
echo "Restart ShellCrash manually for the changes to take effect."
