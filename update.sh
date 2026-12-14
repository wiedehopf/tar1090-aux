#!/bin/bash
set -e

wget -O tfrs.geojson "http://tfr.faa.gov/geoserver/TFR/ows?service=WFS&version=1.0.0&request=GetFeature&typeName=TFR:V_TFR_LOC&outputFormat=json"
jq '.crs.properties.name = "urn:ogc:def:crs:OGC:1.3:CRS84"' < tfrs.geojson > tfrs.geojson.tmp

# The WFS layer has outlines only. Add each TFR's altitudes and UTC times from its FAA detail XML, via a
# prebuilt copy (https://github.com/Mattbusel/faa-tfr-geojson, rebuilt hourly from tfr.faa.gov), as
# FLOOR, CEILING, EFFECTIVE, EXPIRES and a ready-made LABEL ("VIP / SFC-17999ft AGL / 12-16 23:45Z-12-17 05:15Z").
# If that download fails the outlines are published as before, with LABEL = LEGAL.
if wget -q -T 30 -O tfr-detail.json "https://github.com/Mattbusel/faa-tfr-geojson/releases/latest/download/tfr.json"; then
    detail=tfr-detail.json
else
    echo '{"tfrs":[]}' > tfr-detail.json
    detail=tfr-detail.json
fi
jq --slurpfile d "$detail" '
  def ft($v; $ref): if $v == null then "?" elif $v == 0 and $ref == "AGL" then "SFC" else "\($v | if . == floor then floor else . end)ft \($ref // "")" end;
  def t($y): if . == null then null elif .[0:4] == $y then .[5:10] + " " + .[11:16] + "Z" else .[0:10] + " " + .[11:16] + "Z" end;
  ($d[0].tfrs | map({key: .notam_id, value: (.areas as $a | {
      FLOOR: ($a | map(ft(.floor_ft; .floor_ref)) | unique | if length == 1 then .[0] else null end),
      CEILING: ($a | map(ft(.ceiling_ft; .ceiling_ref)) | unique | if length == 1 then .[0] else null end),
      EFFECTIVE: ($a | map(.effective_utc) | map(select(. != null)) | min),
      EXPIRES: (if ($a | length) == 0 or any($a[]; .expires_utc == null) then null else ($a | map(.expires_utc) | max) end)
    })}) | from_entries) as $m
  | .features |= map(
      (.properties.NOTAM_KEY // "" | split("-")[0]) as $id
      | .properties += ($m[$id] // {})
      | .properties.LABEL = ([.properties.LEGAL,
          (if .properties.FLOOR != null and .properties.CEILING != null then "\(.properties.FLOOR)-\(.properties.CEILING)" else empty end),
          (now | strftime("%Y")) as $y
          | (if .properties.EFFECTIVE == null then empty
             elif .properties.EXPIRES == null then "from \(.properties.EFFECTIVE | t($y))"
             else "\(.properties.EFFECTIVE | t($y))-\(.properties.EXPIRES | t($y))" end)
        ] | map(select(. != null and . != "")) | join("\n"))
    )' < tfrs.geojson.tmp > tfrs.geojson.tmp2
mv tfrs.geojson.tmp2 tfrs.geojson.tmp
rm -f tfr-detail.json

# reduce number precision
sed -E -e 's/\s*([0-9-]+\.[0-9]{5})[0-9]*/\1/' < tfrs.geojson.tmp | jq -c > tfrs.geojson

#exit

git add tfrs.geojson
git commit --amend --date "$(date)" -m "aux update"
git push -f
