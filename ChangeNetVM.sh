#!/bin/bash
# ChangeNetVM.sh

# Network icon on the notifications about a NetVM change, so the change is
# recognisable without reading. The cable icon comes from AdwaitaLegacy. When
# the file is missing (other icon set, moved by an update), fall back to the
# icon name and let the notification daemon pick from the current theme.
# Error notifications get no icon on purpose: nothing was changed.
NET_ICON=/usr/share/icons/AdwaitaLegacy/48x48/legacy/network-wired.png
[ -f "${NET_ICON}" ] || NET_ICON=network-wired

# Check if notify-send and zenity are available
if ! command -v notify-send &> /dev/null || ! command -v zenity &> /dev/null; then
    echo "Error: notify-send and zenity are required. Please install them to use notifications and dialogs." >&2
    exit 1
fi

# Get the window ID of the focused window
WINDOW_ID=$(xprop -root _NET_ACTIVE_WINDOW | awk '{print $NF}')

# Qubes sets _QUBES_VMNAME on every AppVM window, dom0 windows don't have it
APPVM=$(xprop -id "${WINDOW_ID}" _QUBES_VMNAME 2>/dev/null | sed -n 's/^_QUBES_VMNAME(STRING) = "\(.*\)"$/\1/p')

if [ -z "${APPVM}" ]; then
    notify-send "Error" "No Qubes AppVM detected for the focused window."
    exit 1
fi

# Empty when the AppVM has no NetVM
CURRENT_NETVM=$(qvm-prefs --get "${APPVM}" netvm 2>/dev/null)

# Build zenity rows (label, name, state) from NetVMs that provide network connectivity, running ones first
# Qubes label is shown as a colored square, state gets a colored mark:
# green Running, red Halted, yellow anything else (Paused, Transient, ...)
NETVM_LIST=()
declare -A NETVM_STATE
while IFS='|' read -r name state label; do
    NETVM_STATE[${name}]=${state}
    case ${state} in
        Running) mark="🟢" ;;
        Halted) mark="🔴" ;;
        *) mark="🟡" ;;
    esac
    case ${label} in
        red) square="🟥" ;;
        orange) square="🟧" ;;
        yellow) square="🟨" ;;
        green) square="🟩" ;;
        blue) square="🟦" ;;
        purple) square="🟪" ;;
        black) square="⬛" ;;
        gray) square="⬜" ;;
        *) square="${label}" ;;
    esac
    current=""
    [ "${name}" = "${CURRENT_NETVM}" ] && current=" (current)"
    NETVM_LIST+=("${square}" "${name}${current}" "${mark} ${state}")
done < <(qvm-ls --no-spinner --raw-data --fields=name,state,label,provides_network | awk -F'|' '
    $4!="True" { next }
    $2=="Running" { print $1 "|" $2 "|" $3; next }
    { rest = rest $1 "|" $2 "|" $3 "\n" }
    END { printf "%s", rest }')

# "(none)" disconnects the AppVM from the network
current=""
[ -z "${CURRENT_NETVM}" ] && current=" (current)"
NETVM_LIST+=("" "(none)${current}" "")

# Use zenity to prompt the user to select from the list (prints the NetVM name column)
# Default zenity height shows only a few rows, so size the dialog to fit all of them
HEIGHT=$((200 + ${#NETVM_LIST[@]} / 3 * 30))
NEW_NETVM=$(zenity --list --title="Change NetVM" --text="Select the new NetVM for ${APPVM}:" --column="Label" --column="NetVM" --column="State" --print-column=2 --height="${HEIGHT}" "${NETVM_LIST[@]}")
NEW_NETVM=${NEW_NETVM% (current)}

# Check if the user canceled the dialog or did not select any option
if [ -z "${NEW_NETVM}" ]; then
    notify-send "Error" "User canceled the operation or did not select a NetVM."
    exit 1
fi

if [ "${NEW_NETVM}" = "(none)" ]; then
    NEW_NETVM=""
elif [ "${NETVM_STATE[${NEW_NETVM}]}" = "Halted" ]; then
    # A running AppVM can't be attached to a halted NetVM
    notify-send -i "${NET_ICON}" "Info" "Starting ${NEW_NETVM}..."
    if ! ERROR=$(qvm-start "${NEW_NETVM}" 2>&1); then
        notify-send "Error" "Failed to start ${NEW_NETVM}: ${ERROR}"
        exit 1
    fi
fi

# Change the NetVM for the detected AppVM
if ! ERROR=$(qvm-prefs "${APPVM}" netvm "${NEW_NETVM}" 2>&1); then
    notify-send "Error" "Failed to change NetVM for ${APPVM}: ${ERROR}"
    exit 1
fi

# Notify about the change
notify-send -i "${NET_ICON}" "Success" "NetVM for ${APPVM} changed to ${NEW_NETVM:-none}"
