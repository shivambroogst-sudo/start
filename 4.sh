#!/bin/bash
set -Eeuo pipefail

# =====================================
# OGHOST AUTO JAVA STARTER
# RAM: 10 GB | CPU: 400% | DISK: 20 GB
# =====================================

RAM="10240M"
CPU_LIMIT="400"
DISK_LIMIT_KB=20480000

echo "================================="
echo "       OGHOST AUTO STARTER"
echo "================================="

# Dependencies
for cmd in python3 cpulimit du; do
    command -v "$cmd" >/dev/null 2>&1 || {
        echo "ERROR: Missing dependency: $cmd"
        exit 1
    }
done

# Locate JAR
JAR=""

if [ -f "server.jar" ]; then
    JAR="server.jar"
else
    shopt -s nullglob
    candidates=(*.*.*.jar)
    shopt -u nullglob

    if [ "${#candidates[@]}" -ne 1 ]; then
        echo "ERROR: server.jar missing or ambiguous JAR files!"
        exit 1
    fi

    JAR="${candidates[0]}"
fi

echo "Checking: $JAR"

# =====================================
# MINECRAFT JAR VERSION DETECTION
# =====================================

VERSION=$(python3 - "$JAR" <<'PY'
import sys, zipfile, re, json

jar = sys.argv[1]
found = set()

def valid(v):
    return bool(re.fullmatch(r'\d+\.\d+(?:\.\d+)?', v))

try:
    with zipfile.ZipFile(jar) as z:

        names = z.namelist()

        # Mojang / Minecraft version metadata
        for name in names:
            if name.endswith("version.json") and name.count("/") <= 2:
                try:
                    data = json.loads(z.read(name))
                    v = data.get("id") or data.get("name")
                    if isinstance(v, str) and valid(v):
                        found.add(v)
                except Exception:
                    pass

        # Official Maven metadata
        allowed = (
            "org.spigotmc:spigot",
            "org.bukkit:craftbukkit",
            "io.papermc.paper:paper",
            "org.purpurmc.purpur:purpur",
            "net.minecraft:server",
            "com.mojang:minecraft-server",
        )

        for name in names:
            if not name.startswith("META-INF/maven/"):
                continue
            if not name.endswith("pom.properties"):
                continue

            try:
                props = {}
                for line in z.read(name).decode(
                    "utf-8", errors="ignore"
                ).splitlines():
                    if "=" in line and not line.strip().startswith("#"):
                        k, v = line.split("=", 1)
                        props[k.strip()] = v.strip()

                coord = props.get("groupId", "") + ":" + props.get("artifactId", "")

                if coord in allowed:
                    v = props.get("version", "")
                    match = re.search(r'\d+\.\d+(?:\.\d+)?', v)
                    if match:
                        found.add(match.group())

            except Exception:
                pass

        # CraftBukkit package fallback (known exact mappings only)
        package_map = {
            "v1_8_R3": "1.8.8",
            "v1_9_R1": "1.9",
            "v1_9_R2": "1.9.4",
            "v1_10_R1": "1.10.2",
            "v1_11_R1": "1.11.2",
            "v1_12_R1": "1.12.2",
            "v1_13_R1": "1.13.1",
            "v1_13_R2": "1.13.2",
            "v1_14_R1": "1.14.4",
            "v1_15_R1": "1.15.2",
            "v1_16_R1": "1.16.1",
            "v1_16_R2": "1.16.3",
            "v1_16_R3": "1.16.5",
            "v1_17_R1": "1.17.1",
            "v1_18_R1": "1.18.1",
            "v1_18_R2": "1.18.2",
            "v1_19_R1": "1.19.2",
            "v1_19_R2": "1.19.3",
            "v1_19_R3": "1.19.4",
            "v1_20_R1": "1.20.1",
            "v1_20_R2": "1.20.2",
            "v1_20_R3": "1.20.4",
            "v1_20_R4": "1.20.6",
        }

        for name in names:
            for package, version in package_map.items():
                if package + "/" in name:
                    found.add(version)

except Exception as e:
    print("INVALID", file=sys.stderr)
    sys.exit(1)

if len(found) != 1:
    print("INVALID", file=sys.stderr)
    sys.exit(1)

print(found.pop())

PY
) || {
    echo "ERROR: Minecraft version not detected!"
    echo "Unknown/non-Minecraft JAR rejected."
    exit 1
}

echo "Detected Minecraft: $VERSION"

# =====================================
# JAVA REQUIREMENT
# =====================================

JAVA_MIN=$(python3 - "$VERSION" <<'PY'
import sys

v = tuple(map(int, sys.argv[1].split(".")))

if v >= (26, 0):
    print(25)
elif v >= (1, 20, 5):
    print(21)
elif v >= (1, 18, 0):
    print(17)
elif v >= (1, 17, 0):
    print(16)
else:
    print(8)
PY
)

echo "Minimum Java requirement: $JAVA_MIN"

# =====================================
# JAR RENAME
# =====================================

TARGET="${VERSION}.jar"

if [ "$JAR" = "server.jar" ]; then
    if [ -e "$TARGET" ]; then
        echo "ERROR: $TARGET already exists!"
        exit 1
    fi

    mv -- "$JAR" "$TARGET"
    JAR="$TARGET"

    echo "Renamed server.jar to $TARGET"
else
    if [ "$JAR" != "$TARGET" ]; then
        echo "ERROR: JAR filename does not match detected version!"
        exit 1
    fi

    echo "Existing versioned JAR verified."
fi

# =====================================
# JAVA AUTO SELECTION
# =====================================

JAVA_BIN=""

for version in 8 11 16 17 21 22 25; do
    if [ "$version" -lt "$JAVA_MIN" ]; then
        continue
    fi

    if command -v "java${version}" >/dev/null 2>&1; then
        JAVA_BIN="java${version}"
        break
    fi
done

# Default Java fallback
if [ -z "$JAVA_BIN" ] && command -v java >/dev/null 2>&1; then

    JAVA_VERSION=$(
        java -version 2>&1 |
        awk -F '"' '/version/ {print $2; exit}'
    )

    if [[ "$JAVA_VERSION" == 1.* ]]; then
        INSTALLED_JAVA=$(echo "$JAVA_VERSION" | cut -d. -f2)
    else
        INSTALLED_JAVA=$(echo "$JAVA_VERSION" | cut -d. -f1)
    fi

    if [[ "$INSTALLED_JAVA" =~ ^[0-9]+$ ]] &&
       [ "$INSTALLED_JAVA" -ge "$JAVA_MIN" ]; then
        JAVA_BIN="java"
    fi
fi

if [ -z "$JAVA_BIN" ]; then
    echo "ERROR: Compatible Java not installed!"
    exit 1
fi

echo "Selected Java: $JAVA_BIN"
"$JAVA_BIN" -version

# =====================================
# DISK CHECK
# =====================================

DISK_USED=$(du -sk . | awk '{print $1}')

if [ "$DISK_USED" -ge "$DISK_LIMIT_KB" ]; then
    echo "ERROR: 8 GB disk allocation reached!"
    exit 1
fi

echo "Disk usage: $((DISK_USED / 1024)) MB"

# =====================================
# START SERVER
# =====================================

echo "================================="
echo "Minecraft: $VERSION"
echo "RAM: 3 GB"
echo "CPU: 100%"
echo "JAR: $JAR"
echo "================================="

exec cpulimit -l "$CPU_LIMIT" -- \
    "$JAVA_BIN" \
    -Xms512M \
    -Xmx"$RAM" \
    -jar "$JAR" nogui
