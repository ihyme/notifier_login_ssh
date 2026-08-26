#!/bin/bash
#
# install-ssh-notify.sh
# SSH login bildirim sistemini TEK KOMUTLA kurar (root gerektirir).
#
# Kullanım:
#   sudo TELEGRAM_BOT_TOKEN="xxx" TELEGRAM_CHAT_ID="yyy" bash install-ssh-notify.sh
#
# veya argümanla:
#   sudo bash install-ssh-notify.sh -t "BOT_TOKEN" -c "CHAT_ID"
#
# Toplu dağıtım (68 sunucu) için script'i her sunucuya kopyalayıp
# aynı komutla çalıştırman yeterli — örnek toplu dağıtım komutu
# script'in altında (parallel-ssh / pssh) yer alıyor.

set -euo pipefail

SCRIPT_PATH="/usr/local/bin/ssh-login-notify.sh"
PAM_FILE="/etc/pam.d/sshd"
PAM_LINE="session optional pam_exec.so ${SCRIPT_PATH}"

# ---------- 1. Root kontrolü ----------
if [[ $EUID -ne 0 ]]; then
    echo "HATA: Bu script root olarak çalıştırılmalı (sudo bash install-ssh-notify.sh ...)" >&2
    exit 1
fi

# ---------- 2. Argümanları / env değişkenlerini al ----------
BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
CHAT_ID="${TELEGRAM_CHAT_ID:-}"

while getopts "t:c:h" opt; do
    case "$opt" in
        t) BOT_TOKEN="$OPTARG" ;;
        c) CHAT_ID="$OPTARG" ;;
        h)
            echo "Kullanım: $0 -t BOT_TOKEN -c CHAT_ID"
            exit 0
            ;;
        *) ;;
    esac
done

if [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]]; then
    echo "HATA: TELEGRAM_BOT_TOKEN ve TELEGRAM_CHAT_ID gerekli." >&2
    echo "Örnek: sudo TELEGRAM_BOT_TOKEN=xxx TELEGRAM_CHAT_ID=yyy bash $0" >&2
    exit 1
fi

# ---------- 3. Gereken paketleri kontrol et ----------
if ! command -v curl &>/dev/null; then
    echo ">> curl bulunamadı, kuruluyor..."
    if command -v apt-get &>/dev/null; then
        apt-get update -qq && apt-get install -y -qq curl
    elif command -v yum &>/dev/null; then
        yum install -y -q curl
    elif command -v dnf &>/dev/null; then
        dnf install -y -q curl
    else
        echo "HATA: Paket yöneticisi tanınamadı, curl'u manuel kur." >&2
        exit 1
    fi
fi

# ---------- 4. Bildirim script'ini yaz ----------
echo ">> Bildirim script'i yazılıyor: ${SCRIPT_PATH}"
cat > "$SCRIPT_PATH" <<EOF
#!/bin/bash
# Otomatik oluşturuldu — install-ssh-notify.sh tarafından

if [ "\$PAM_TYPE" != "open_session" ]; then
    exit 0
fi

BOT_TOKEN="${BOT_TOKEN}"
CHAT_ID="${CHAT_ID}"
HOSTNAME_VAL=\$(hostname)
LOGIN_USER="\$PAM_USER"
LOGIN_IP="\${PAM_RHOST:-bilinmiyor}"
LOGIN_DATE=\$(date '+%Y-%m-%d %H:%M:%S')

MESSAGE="🔐 SSH Girişi
Sunucu: \${HOSTNAME_VAL}
Kullanıcı: \${LOGIN_USER}
IP: \${LOGIN_IP}
Tarih: \${LOGIN_DATE}"

curl -s -m 10 -X POST "https://api.telegram.org/bot\${BOT_TOKEN}/sendMessage" \\
    -d chat_id="\${CHAT_ID}" \\
    -d text="\${MESSAGE}" > /dev/null &
EOF

chmod 700 "$SCRIPT_PATH"
chown root:root "$SCRIPT_PATH"

# ---------- 5. PAM'e ekle (idempotent) ----------
if grep -qF "$PAM_LINE" "$PAM_FILE" 2>/dev/null; then
    echo ">> PAM satırı zaten mevcut, atlanıyor."
else
    echo ">> PAM konfigürasyonuna ekleniyor: ${PAM_FILE}"
    cp "$PAM_FILE" "${PAM_FILE}.bak.$(date +%s)"
    echo "$PAM_LINE" >> "$PAM_FILE"
fi

# ---------- 6. Test mesajı gönder ----------
echo ">> Test mesajı gönderiliyor..."
TEST_RESPONSE=$(curl -s -m 10 -X POST "https://api.telegram.org/bot${BOT_TOKEN}/sendMessage" \
    -d chat_id="${CHAT_ID}" \
    -d text="✅ $(hostname) üzerinde SSH bildirim sistemi kuruldu.")

if echo "$TEST_RESPONSE" | grep -q '"ok":true'; then
    echo ">> Test mesajı başarıyla gönderildi. Telegram'ı kontrol et."
else
    echo "UYARI: Test mesajı gönderilemedi, BOT_TOKEN/CHAT_ID değerlerini kontrol et." >&2
    echo "Yanıt: $TEST_RESPONSE" >&2
fi

echo ">> Kurulum tamamlandı: $(hostname)"

# -----------------------------------------------------------------
# toplu dağıtım örneği (bu satırlar çalıştırılmaz, referans):
#
#   parallel-ssh -h hosts.txt -l root -x "-tt" \
#     "curl -sSL http://senin-sunucun/install-ssh-notify.sh | \
#      TELEGRAM_BOT_TOKEN=xxx TELEGRAM_CHAT_ID=yyy bash"
#
#   veya basit bir for-loop ile:
#
#   for host in $(cat hosts.txt); do
#     scp install-ssh-notify.sh root@$host:/tmp/
#     ssh root@$host "TELEGRAM_BOT_TOKEN=xxx TELEGRAM_CHAT_ID=yyy bash /tmp/install-ssh-notify.sh"
#   done
# -----------------------------------------------------------------
