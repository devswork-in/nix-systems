# Phoenix lockout recovery

Use this when `ssh phoenix` fails after a deploy. Phoenix (`phoenix-arm`) is an
OCI Ampere instance. Preserve the existing instance: do not terminate or
recreate it. A new Always Free ARM allocation may not be available.

**During or after storage work, start with the [storage handoff](#storage-handoff).**
Do not follow the reset or detach steps below for a suspected disk fault.

Set these first. The values come from the OCI console and your local SSH
config:

```bash
REGION=<oci region>  I=<instance OCID>  KEY=<path to RSA private key>
PUBLIC_IP=<public IP>  TS_IP=<tailscale IP>  USER_NAME=<admin user>
GATEWAY_HOST=<gateway hostname>
```

## 1. Classify the failure

Run from a workstation:

```bash
ping -c2 $PUBLIC_IP
tailscale ping phoenix
curl -sk -o /dev/null -w '%{http_code}\n' https://$GATEWAY_HOST/health
ssh -v -o BatchMode=yes -o IdentitiesOnly=yes -i $KEY \
  $USER_NAME@$TS_IP true 2>&1 | grep -E 'Remote protocol|Offering|denied|kex_exchange'
```

| Symptom | Likely cause | Go to |
| --- | --- | --- |
| No ping or Tailscale | Instance down or stuck | 2 |
| `kex_exchange_identification`, no banner | sshd hung or the host is shutting down | 2 |
| Banner, key offered, `Permission denied (publickey)` with the configured key | Login shell missing, bad home permissions, or missing authorized keys | 3 |

A correct key that is rejected is almost never a key problem. sshd refuses
users whose login shell does not exist. Check the shell first.

## 2. Reboot

Re-authenticate if the CLI session has expired:

```bash
oci session authenticate --region $REGION --profile-name DEFAULT
oci compute instance action --instance-id $I --action RESET --auth security_token
```

- Use `RESET`, not `SOFTRESET`. A soft reset waits for the guest to shut down
  cleanly and can sit in `STOPPING` for 10 or more minutes.
- While the instance is in `STOPPING`, any other action returns `Conflict`.
  Wait for it to finish.

## 3. Get a console

Create a console connection. OCI accepts RSA keys only:

```bash
oci compute instance-console-connection create --instance-id $I \
  --ssh-public-key-file $KEY.pub --auth security_token
CC=<console connection OCID>
```

The serial service offers only legacy `ssh-rsa` host keys, so allow them
explicitly. Without these options the connection fails silently:

```bash
P="ssh -i $KEY -o IdentitiesOnly=yes -W %h:%p -p 443 $CC@instance-console.$REGION.oci.oraclecloud.com"
O="-i $KEY -o IdentitiesOnly=yes -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa"

# Serial console: shows the kernel and systemd log and a getty. Exit with `~.`
ssh $O -o ProxyCommand="$P" $I

# VNC console: the only place the GRUB menu is drawn
ssh $O -o ProxyCommand="$P" -N -L localhost:5900:$I:5900 $I
nix shell nixpkgs#tigervnc -c vncviewer localhost:5900
```

A password login on the serial getty fails the same way as SSH when the login
shell is missing (`Cannot execute .../fish`). The NixOS login prompt cannot
fall back to `sh`.

## 4. Boot a previous generation

GRUB does not render on the serial console: its output goes straight from the
`efi_uga.mod` error to the kernel. Use VNC instead.

1. Open the VNC viewer and focus its window.
2. Run `RESET` from step 2.
3. Hold the down arrow while the instance boots. GRUB waits 5 seconds.
4. Choose **NixOS - All configurations**, then the newest known-good entry.
   Entries are listed newest first, so the second entry is the generation
   before the broken deploy.
5. Log in over SSH or VNC.

In GRUB:

| Key | Action |
| --- | --- |
| Arrow keys, `Enter` | Select an entry |
| `e` | Edit the entry for this boot only |
| `Ctrl-x` or `F10` | Boot the edited entry |
| `Esc` | Discard the edit and go back |

Choose the fix by failure:

| Failure | What works |
| --- | --- |
| Bad config: missing shell, sshd, users, firewall | Boot the previous generation |
| A service hangs boot or shutdown | Edit the entry and append `systemd.mask=<unit>` to the `linux` line |
| Console only, no network | Append `systemd.unit=rescue.target`. This needs the root password, which was rejected during the incident |
| The initrd fails to mount root | Append `boot.shell_on_fail` to get an initrd shell |
| Every generation is broken | Capture console logs. Require confirmed same-instance recovery and explicit operator approval before any stop or detach. |

A generation selected in GRUB lasts for one boot only. Before the next reboot,
make the good generation the default:

```bash
sudo nixos-rebuild switch --rollback   # or deploy a fixed configuration
```

GRUB draws only on the VNC console. To make it appear on the serial console as
well, set this in Phoenix's configuration:

```nix
boot.loader.grub.extraConfig = ''
  serial
  terminal_input serial console
  terminal_output serial console
'';
```

## 5. Find the cause

```bash
journalctl -b -1 -u sshd --no-pager | tail -50
getent passwd $USER_NAME root
ls -l /run/current-system/sw/bin/fish
ls -ld ~ ~/.ssh ~/.ssh/authorized_keys /etc/ssh/authorized_keys.d/*
diff <(nix-store -qR /nix/var/nix/profiles/system | sort) \
     <(nix-store -qR /run/current-system | sort) | head
```

## 6. Fix and redeploy

Fix the configuration in this repository and deploy:

```bash
nix run github:serokell/deploy-rs -- .#phoenix-arm
ssh phoenix 'echo ok; ls /run/current-system/sw/bin/fish'
```

Remove the console connection afterwards:

```bash
oci compute instance-console-connection delete \
  --instance-console-connection-id $CC --force --auth security_token
```

## Storage handoff

**Phoenix runs NixOS on aarch64.** OCI controls the volume, but its launch
image metadata does not establish the running OS. Before guest-side work,
verify `nixos-version`, `uname -m`, `lsblk` and `findmnt` against the layout
below. Stop on mismatch. Use Nix for missing tools; do not assume `apt`,
cloud-init auto-growth, OCI guest utilities or Ubuntu recovery commands.

**Keep the existing OCI instance (`infra-prod`, ARM, `ssh phoenix`).** Downtime
is acceptable. Do not terminate, rebuild or stop/start it as a troubleshooting
shortcut. Another ARM allocation may not be available. `infra-dev` (`ssh x86`)
is a different VM; `phoenix-x86` is a local test target, not a recovery server.

### Before expansion — 2026-12-26 UTC

- 09:49: generation 205. 09:51: operator deployed generation 206. Fresh SSH
  worked; `/run/current-system` matched the evaluated `phoenix-arm` output.
  SSH, nginx, gateway and Tailscale active, zero failed system units, daily GC.
  `/run/booted-system` still showed `20261007.2efa67f`. **Generation 206 has
  not been verified through a reboot.** No resize, partition write or backup
  creation during these checks.
- `/dev/sda` GPT, 50,010,783,744 bytes. `/dev/sda15` EFI starts at sector
  2048, 103,809,536 bytes. `/dev/sda1` ext4 starts at sector 206848,
  49,904,860,672 bytes, physically last. Root had 14 GiB free after deployment.
- OCI reported 47 GB per boot volume. Target **100 GB** Phoenix + 47 GB dev
  leaves 53 GB under the 200 GB allowance. This fits a restored pre-change
  47 GB volume, not a second 100 GB volume. It does not prove attachability.
- Pre-change off-host evidence (`~/.local/state/phoenix-storage/preflight.GUDcaR/`)
  was verified and removed after post-expansion cleanup. The 150 GiB
  disposable image was a rehearsal, not the approved target. GPT growth kept
  both starts and EFI unchanged; ext4 was tested separately offline.
- Pre-change gates (pricing, console access, boot backup) were completed before
  expansion; see the record below. For [OCI boot volume
  replacement](https://docs.oracle.com/en-us/iaas/Content/Compute/Tasks/replacingbootvolume.htm),
  check image and launch compatibility and enable Preserve Boot Volume.

### Online expansion completed — 2026-12-26 UTC

- No compute, shape, networking, VPU, or `infra-dev` changes.
- Billing check (`oci usage-api`, 90d `COST`+`USAGE`): plan `PAYG` (`SGD`),
  every item `0.0 SGD`; only Block Storage SKU `B91445` (`Block Volume - Free`),
  zero `B91962` VPU usage. Watch `usage-api` 24–72h post-resize; lowering
  `vpus-per-gb` to `10` is a storage-only online change if charges appear.
- Note: Always Free docs (2026-06-12) list A1 as 1,500 OCPU-hr / 9,000 GB-hr
  (2 OCPU / 12 GB), while live tenancy bills 4 OCPU / 24 GB at `0.0 SGD`.
  Do not terminate or recreate `infra-prod`.
- Pre-change safeguards:
  - Manual `FULL` boot volume backup `infra-prod-pre-100gb-20261226T100549Z`
    (`AVAILABLE`, `47 GB`, `free-tier-retained: true`) verified prior to resize.
  - Serial console connection created, verified live (`phoenix login:`), then
    deleted after expansion completed.
- OCI online resize: `infra-prod (Boot Volume)` `47 GB -> 100 GB`
  (`102400 MB`, `AVAILABLE`, `vpus-per-gb: 120`, `free-tier-retained: true`).
  `total-free-storage-gb`: `used=147`, `available=53` (fits restored `47 GB`
  backup at `194/200 GB`).
- NixOS guest online expand (`PARAVIRTUALIZED`, kernel `6.18.55 aarch64`):
  - Rescanned `/sys/class/block/sda/device/rescan` -> `107374182400 B`.
  - `sfdisk --no-reread -N 1 /dev/sda` (rehearsed + dry-run matched): only
    `last-lba` (`97677278 -> 209715166`) and `/dev/sda1` `size`
    (`97470431 -> 209508319`) changed; `sda1` start `206848`, `sda15` EFI
    (`2048`, `202753`), and UUIDs/PARTUUIDs unchanged.
  - `partx -u -n 1 /dev/sda` + online `resize2fs /dev/sda1`: root
    `45G -> 97G` (`31G` used, `67G` avail, `32%` after cleanup), `/boot/efi`
    mounted `rw`.
- Post-expansion verification & cleanup:
  - Rebooted cleanly onto generation 207 (`97G` root, EFI `rw`, 0 failed units).
  - Switched live to generation 208 (`x86_64-linux` binfmt active, `cores = 0`,
    `agent-rc-tmux` active with `claude`/`agy1-4`/`shell` + `codex` daemon).
    `tx/android` and `soma` `:app:assembleDebug` both passed.
  - Post-change `FULL` backup `infra-prod-post-100gb-gen208-20261226T103721Z`
    (`100 GB`) was created, then both OCI backups and off-host
    `~/.local/state/phoenix-storage/` were deleted per operator request.
    No OCI boot volume backup currently exists.
- Pending: accept Claude folder trust prompt once in `F1`, check `usage-api`
  after 24–72h, and confirm one cold boot on generation 208 when convenient.
  Remember: `ssh -F ~/.ssh/config phoenix` if default `ssh` hits nix-store
  `20-systemd-ssh-proxy.conf` permission error.

### Before any change

1. Keep deployments separate. Confirm fresh SSH, gateway and blog responses,
   working console access (section 3), and a known bootable generation. Pause
   builds and writes. Confirm OCI instance, attached volume, costs and recovery
   procedure for this exact instance. Never identify a volume by size alone.
2. Keep an operator-only log **off Phoenix**. Record UTC, target IDs, exact
   redacted command, exit code, before/after evidence and next safe step for
   every operation. Mark writes pending before issuing them. On interruption,
   re-read live state before retrying. Do not commit private IDs or credentials.
3. Save `sfdisk --dump /dev/sda` output off-host with authorized privileges.
   Require a matching `AVAILABLE` boot backup and verify restore feasibility;
   Git does not preserve the boot environment, gateway state or agent sessions.
   Rehearse on a disposable disk. Stop without approval or a recovery path.

### If interrupted

Compare OCI capacity and attachment with these read-only checks via SSH or console:

```bash
lsblk -b -o NAME,SIZE,START,PTTYPE,FSTYPE,MOUNTPOINT
findmnt -no SOURCE,FSTYPE,OPTIONS /
df -h /
readlink /nix/var/nix/profiles/system
readlink -f /run/{current,booted}-system
systemctl --failed
```

- Larger OCI volume only: verify disk rescan before any partition operation.
- Larger disk only: inspect a partition dry run. Only the root end may move.
  Stop on changed starts, EFI changes, device mismatch or unexpected GPT errors.
- Larger partition only: confirm the kernel sees its new size before ext4 growth.
  Never shrink, reformat, replay the old GPT or run filesystem repair on mounted root.
- Boot failure: capture console output first. A previous generation can fix a
  configuration fault, not GPT or ext4 damage. For disk damage, preserve the
  original volume and confirm same-instance recovery with OCI before stopping,
  detaching or replacing anything. Escalate rather than recreate the VM.
- Do not declare success until a controlled, operator-approved reboot returns
  on the same instance, root is writable at expected capacity, EFI is mounted,
  fresh SSH works, services and both HTTPS endpoints pass, and agent commands
  and TX/Soma builds work. Record results and remaining issues off-host.

## Incident

- **Trigger:** commit `35eea11` set
  `environment.systemPackages = lib.mkForce [...]` on Phoenix to trim the
  closure.
- **What broke:** `mkForce` replaced every package other modules add,
  including the `fish` binary from `programs.fish.enable`. The admin user and
  `root` both use fish, so sshd rejected valid keys and the serial getty could
  not start a shell.
- **Recovery:** `RESET`, then the VNC console, then the previous generation in
  GRUB.
- **Incomplete fix:** restoring only `fish` allowed login, but left core
  commands and D-Bus policy files missing. Activation failed with
  `Sender is not authorized to send message` and the gateway stayed down.
- **Fix:** remove the forced package list, retaining NixOS module defaults.
  Assertions in `profiles/base.nix` require login shells, coreutils, systemd
  and D-Bus in the system profile. Evaluation alone does not prove a safe
  switch: verify a fresh SSH login, service state and gateway health.
- **Gateway rollback:** the gw unit owns `/var/lib/llm-gateway` as
  `llm-gateway`. Preserve `credentials.json` and verify that user can read
  state after any ownership change.
