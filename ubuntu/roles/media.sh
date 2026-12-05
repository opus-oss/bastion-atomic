# Media server role: Jellyfin (GPU transcoding through VA-API), always on, Claude Desktop started
# at login. Sourced by ubuntu/install.sh after the base hardening, with its helpers (APT, put,
# pinned_key, log). Its files under roles/media/etc are already in /etc by then.
#
#   sudo bash ubuntu/install.sh media
#
# Nothing in the base hardening is relaxed. What it adds to the attack surface: port 8096 from
# private addresses only (roles/media/etc/bastion/nftables-input.d/media.nft), served by a
# sandboxed jellyfin.service (jellyfin.service.d/50-bastion.conf).

JELLYFIN_FPR=4918AABC486CA052358D778D49023CD01DE21A7B
JELLYFIN_KEY=https://repo.jellyfin.org/jellyfin_team.gpg.key

log "Media role: Jellyfin"
pinned_key "$JELLYFIN_KEY" "$JELLYFIN_FPR" /etc/apt/keyrings/bastion-jellyfin.gpg
"${APT[@]}" update
# jellyfin pulls in jellyfin-server, jellyfin-web and jellyfin-ffmpeg, which carries its own Mesa
# and Intel VA-API drivers. vainfo is for checking the GPU by hand.
"${APT[@]}" install jellyfin vainfo
policy=$(apt-cache policy jellyfin-server)
[[ $policy == *repo.jellyfin.org* ]] || { echo "jellyfin-server is not from repo.jellyfin.org:"; echo "$policy"; exit 1; } >&2

# Libraries live here: readable by Jellyfin (ProtectHome keeps it out of /home), owned by the
# user who ran the installer so they can copy media in without sudo.
owner=root
[[ -n ${SUDO_USER:-} && $SUDO_USER != root ]] && owner=$SUDO_USER
for d in /srv/media /srv/media/movies /srv/media/shows /srv/media/music; do
  [[ -d $d ]] || install -d -m 0755 -o "$owner" -g "$owner" "$d"
done

systemctl daemon-reload
systemctl enable jellyfin.service
systemctl restart jellyfin.service
# Fails the install if the sandbox keeps it from starting, rather than leaving it half-up.
# Up to 30 minutes: a first start under emulation (CI's arm64 leg runs on TCG) is very slow. Gives up
# early if the unit has failed, and prints its log (without .NET stack frames) either way.
healthy() { [[ $(curl -fsS --max-time 5 http://127.0.0.1:8096/health 2>/dev/null) == Healthy ]]; }
for _ in $(seq 360); do
  healthy && break
  systemctl -q is-failed jellyfin.service && break
  sleep 5
done
healthy || { journalctl -u jellyfin.service -n 400 --no-pager | grep -vE "^\S+ \S+ \S+ \S+ \S+:\s+at " | tail -n 40 >&2; echo "jellyfin did not come up" >&2; exit 1; }
echo "jellyfin: healthy on :8096"

log "Media role: always on"
# logind.conf.d and sleep.conf.d take effect at the next boot (restarting logind mid-session is not
# worth it).
# Belt and braces with sleep.conf.d: nothing can reach the sleep targets.
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
dconf update
