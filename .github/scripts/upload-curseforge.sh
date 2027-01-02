#!/usr/bin/env bash
# Upload a packaged release ZIP to CurseForge.
# Usage: CF_API_TOKEN=... CF_PROJECT_ID=... upload-curseforge.sh <tag> <zip>
set -euo pipefail

tag=${1:?tag is required}
zip=${2:?path to the release ZIP is required}
: "${CF_API_TOKEN:?CF_API_TOKEN is not set}"
: "${CF_PROJECT_ID:?CF_PROJECT_ID is not set}"

addon=TheArtfulDodgersLedger
api=https://wow.curseforge.com/api

if [[ $tag == *alpha* ]]; then
	release_type=alpha
elif [[ $tag == *beta* ]]; then
	release_type=beta
elif [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
	release_type=release
else
	echo "Cannot determine a release type for tag '$tag'" >&2
	exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

unzip -p "$zip" "$addon/CHANGELOG.md" > "$work/changelog.md"
unzip -p "$zip" "$addon/$addon.toc" > "$work/addon.toc"

# Interface numbers map to game version names, e.g. 120105 -> 12.1.5
interfaces=$(sed -n 's/^## Interface:[[:space:]]*//p' "$work/addon.toc" | tr -d '\r' | tr ',' ' ')
names=()
for interface in $interfaces; do
	names+=("$((interface / 10000)).$((interface / 100 % 100)).$((interface % 100))")
done
if ((${#names[@]} == 0)); then
	echo "No interface versions found in $addon.toc" >&2
	exit 1
fi

curl -sS --fail-with-body -H "X-Api-Token: $CF_API_TOKEN" \
	-o "$work/versions.json" "$api/game/wow/versions" || {
	cat "$work/versions.json" >&2 || true
	exit 1
}

version_ids=()
for name in "${names[@]}"; do
	id=$(jq -r --arg name "$name" 'map(select(.name == $name)) | first | .id // empty' "$work/versions.json")
	if [[ -z $id ]]; then
		echo "CurseForge has no game version named '$name'" >&2
		exit 1
	fi
	version_ids+=("$id")
done

jq -n \
	--arg displayName "$tag" \
	--arg releaseType "$release_type" \
	--rawfile changelog "$work/changelog.md" \
	--argjson gameVersions "$(IFS=,; echo "[${version_ids[*]}]")" \
	'{$displayName, $releaseType, $changelog, changelogType: "markdown", $gameVersions}' \
	> "$work/metadata.json"

echo "Uploading $tag ($release_type) for game versions ${names[*]}"

# No automatic retry: a retried upload could publish the file twice.
curl -sS --fail-with-body -H "X-Api-Token: $CF_API_TOKEN" \
	-F "metadata=<$work/metadata.json" \
	-F "file=@$zip;filename=$addon-$tag.zip" \
	-o "$work/result.json" \
	"$api/projects/$CF_PROJECT_ID/upload-file" || {
	cat "$work/result.json" >&2 || true
	exit 1
}

echo "Uploaded CurseForge file $(jq -er '.id' "$work/result.json")"
