#!/bin/bash
set -euo pipefail
# Path to the config file
config_file="${STASH_CONFIG_FILE:-/root/.stash/config.yml}"

if [ ! -f "$config_file" ]; then
    echo "Warning: Config file not found at $config_file" >&2
    echo "This appears to be a fresh install. Skipping plugin/scraper dependency install; complete the setup wizard at http://<host>:9999" >&2
else
    # Extract the plugins_path from the config file
    plugins_path=$(grep -E '^plugins_path:' "$config_file" | sed 's/plugins_path:[ ]*//' || true)

    # Extract the scrapers_path from the config file
    scrapers_path=$(grep -E '^scrapers_path:' "$config_file" | sed 's/scrapers_path:[ ]*//' || true)

    # Initialize an empty variable to store the contents
    all_requirements=""

    # Check if plugins_path was found
    if [ -z "$plugins_path" ]; then
        echo "Warning: plugins_path not found in $config_file"
    else
        echo "Parsing plugin dependencies"
        # Find all requirements.txt files in plugins_path and process them
        while IFS= read -r -d '' file; do
            # Append the contents of the file to the variable
            all_requirements+="$(cat "$file")"$'\n'
        done < <(find "$plugins_path" -type f -name "requirements.txt" -print0)
    fi

    # Check if scrapers_path was found
    if [ -z "$scrapers_path" ]; then
        echo "Warning: scrapers_path not found in $config_file"
    else
        echo "Parsing scraper dependencies"
        # Find all requirements.txt files in scrapers_path and process them
        while IFS= read -r -d '' file; do
            # Append the contents of the file to the variable
            all_requirements+="$(cat "$file")"$'\n'
        done < <(find "$scrapers_path" -type f -name "requirements.txt" -print0)
    fi

    # Check if any requirements were found
    if [ -z "$all_requirements" ]; then
        echo "No requirements found in either path."
    else
        # Define the output file path
        output_file="/root/.stash/requirements.txt"

        # Resolve and install plugin/scraper dependencies. Every step is checked
        # explicitly because `set -e` does not apply inside a function that is
        # called as an `if` condition.
        install_requirements() {
            local requirements_file="$1"

            # Ensure the output directory exists
            mkdir -p "$(dirname "$output_file")" || return 1

            # Create a virtual environment and activate it
            python3 -m venv "${PY_VENV}" || return 1
            source "${PY_VENV}/bin/activate" || return 1

            # Install pip-tools
            pip install pip-tools || return 1

            # Use pip-compile to resolve and deduplicate the requirements
            pip-compile "$requirements_file" --output-file "$output_file" || return 1

            echo "Deduplicated requirements have been saved to $output_file"
            echo '───────────────────────────────────────

Installing dependencies...

───────────────────────────────────────
            '

            # Install the dependencies from the output file
            pip install -r "$output_file" || return 1
        }

        # Write the combined requirements to a temporary file
        temp_requirements_file=$(mktemp)
        echo "$all_requirements" >"$temp_requirements_file"

        # A failure here must not stop Stash from starting: plugins with missing
        # dependencies will fail on their own, but the app stays available.
        if ! install_requirements "$temp_requirements_file"; then
            echo '
───────────────────────────────────────

WARNING: Installing plugin/scraper Python dependencies failed.
Stash will still start, but plugins or scrapers that need these
dependencies may not work. See the pip output above for the cause.' >&2
            if grep -qE '(^|[[:space:]@])git\+' "$temp_requirements_file" && ! command -v git >/dev/null 2>&1; then
                echo '
At least one requirements.txt uses a git+ URL, which needs git,
and git is not installed in this image. Use the full image
(nerethos/stash:latest), or see "Plugin Dependencies" in the README.' >&2
            fi
            echo '
───────────────────────────────────────' >&2
        fi

        # Clean up the temporary file
        rm -f "$temp_requirements_file"
    fi
fi

PUID=${PUID:-911}
PGID=${PGID:-911}
if [ -z "${1:-}" ]; then
    set -- "stash"
fi
echo '
───────────────────────────────────────

This is an unofficial docker image created by nerethos.'
echo '
───────────────────────────────────────'
echo '
To support stash development visit:
https://opencollective.com/stashapp

───────────────────────────────────────'
echo '
Changing to user provided UID & GID...
'

groupmod -o -g "$PGID" stash
usermod -o -u "$PUID" stash
echo '
───────────────────────────────────────
GID/UID
───────────────────────────────────────'
echo "
UID:${PUID}
GID:${PGID}"
echo '
───────────────────────────────────────'
echo '
Starting stash...

───────────────────────────────────────
'
exec "$@"
