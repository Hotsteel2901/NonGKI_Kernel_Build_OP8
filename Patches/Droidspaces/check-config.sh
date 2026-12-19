#!/usr/bin/env bash
# Verify the effective Linux 4.19 config after olddefconfig, not just the fragment.
set -eu
config=${1:?expected a .config path}
[[ -s "$config" ]] || { echo "::error::Missing or empty kernel config: $config"; exit 1; }
dir=$(dirname "$0")
failed=0
for key in NAMESPACES PID_NS UTS_NS IPC_NS; do
    if ! grep -qxF "CONFIG_$key=y" "$config"; then
        echo "::error::DroidSpaces cannot start containers without CONFIG_$key=y"
        failed=1
    fi
done
for key in SECCOMP SECCOMP_FILTER USER_NS CGROUPS; do
    if ! grep -qxF "CONFIG_$key=y" "$config"; then
        echo "::warning::DroidSpaces unprivileged containers require CONFIG_$key=y"
    fi
done
for key in CPUSETS MEMCG_SWAP MACVLAN NET_NS VETH BRIDGE NF_CT_NETLINK; do
    if ! grep -qxF "CONFIG_$key=y" "$config"; then
        echo "::warning::DroidSpaces optional feature missing CONFIG_$key=y"
    fi
done
if [[ "${DROIDSPACES_FIREWALL:-false}" == true ]]; then
    while IFS= read -r option; do
        [[ "$option" == CONFIG_*=y ]] || continue
        if ! grep -qxF "$option" "$config"; then
            echo "::warning::DroidSpaces firewall option unavailable: $option"
        fi
    done < "$dir/firewall.config"
fi
exit "$failed"
