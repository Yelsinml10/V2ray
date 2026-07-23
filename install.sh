#!/bin/bash

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
WHITE='\033[1;37m'
NC='\033[0m'

V2RAY_VERSION="v5.51.2"
V2RAY_URL="https://github.com/v2fly/v2ray-core/releases/download/${V2RAY_VERSION}/v2ray-linux-arm64-v8a.zip"

INSTALL_DIR="/usr/local/v2ray"
CONFIG_FILE="${INSTALL_DIR}/config.json"
SERVICE_FILE="/etc/systemd/system/v2ray.service"
CERT_DIR="${INSTALL_DIR}/cert"

DOMAIN=""
SERVER_IP=""
PORT="443"
UUID=""
PASSWORD=""
METHOD="aes-256-gcm"

PATH_WS="/"
WS_HOST=""
SERVICE_NAME="grpc"

PROTOCOL=""
TRANSPORT="tcp"
SECURITY="none"
SSL_TYPE="none"

header() {
    clear 2>/dev/null || true

    echo -e "${BLUE}╔═══════════════════════════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║${GREEN}                 V2RAY MANAGER - ARM64 VPS                    ${BLUE}║${NC}"
    echo -e "${BLUE}╚═══════════════════════════════════════════════════════════════╝${NC}"
    echo
}

pause_screen() {
    echo
    read -r -p "Presiona Enter para continuar..." _
}

require_root() {
    if [[ "$EUID" -ne 0 ]]; then
        echo -e "${RED}[!] Ejecuta el script como root:${NC}"
        echo "    sudo bash script.sh"
        exit 1
    fi
}

read_value() {
    local variable="$1"
    local prompt="$2"
    local default_value="$3"
    local value

    read -r -p "$(echo -e "${YELLOW}${prompt}${NC}")" value
    [[ -z "$value" ]] && value="$default_value"

    printf -v "$variable" '%s' "$value"
}

read_option() {
    local variable="$1"
    local prompt="$2"
    local value

    while true; do
        read -r -p "$(echo -e "${YELLOW}${prompt}${NC}")" value

        if [[ "$value" =~ ^[0-9]+$ ]]; then
            printf -v "$variable" '%s' "$value"
            return 0
        fi

        echo -e "${RED}[!] Debes introducir un número.${NC}"
    done
}

get_server_ip() {
    SERVER_IP=$(curl -4 -fsS --max-time 5 https://ifconfig.me 2>/dev/null || true)

    if [[ -z "$SERVER_IP" ]]; then
        SERVER_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    fi

    [[ -z "$SERVER_IP" ]] && SERVER_IP="127.0.0.1"
}

generate_uuid() {
    if [[ -r /proc/sys/kernel/random/uuid ]]; then
        cat /proc/sys/kernel/random/uuid
    elif command -v uuidgen >/dev/null 2>&1; then
        uuidgen
    else
        date +%s%N | sha256sum | cut -c1-32
    fi
}

generate_password() {
    generate_uuid | cut -d'-' -f1
}

encode_base64() {
    if base64 --help 2>/dev/null | grep -q -- "-w"; then
        printf '%s' "$1" | base64 -w 0
    else
        printf '%s' "$1" | base64 | tr -d '\n'
    fi
}

url_encode() {
    python3 - "$1" <<'PY'
import sys
from urllib.parse import quote

print(quote(sys.argv[1], safe="/"), end="")
PY
}

validate_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( "$1" >= 1 && "$1" <= 65535 ))
}

is_ip_address() {
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
}

install_v2ray() {
    echo -e "${GREEN}[*] Instalando V2Ray ${V2RAY_VERSION}...${NC}"

    apt-get update -y || return 1
    apt-get install -y wget unzip curl openssl certbot python3 || return 1

    mkdir -p "$INSTALL_DIR"
    cd "$INSTALL_DIR" || return 1

    if ! wget -q --show-progress "$V2RAY_URL" -O v2ray.zip; then
        echo -e "${RED}[!] No se pudo descargar V2Ray.${NC}"
        return 1
    fi

    if ! unzip -o v2ray.zip >/dev/null 2>&1; then
        echo -e "${RED}[!] No se pudo descomprimir V2Ray.${NC}"
        return 1
    fi

    rm -f v2ray.zip
    chmod +x v2ray v2ctl 2>/dev/null || true

    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=V2Ray Core Service
After=network.target

[Service]
Type=simple
User=root
ExecStart=${INSTALL_DIR}/v2ray run -config ${CONFIG_FILE}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable v2ray >/dev/null 2>&1

    echo -e "${GREEN}[✓] V2Ray instalado correctamente.${NC}"
}

generate_self_signed() {
    mkdir -p "$CERT_DIR"

    openssl genrsa \
        -out "${CERT_DIR}/key.pem" \
        2048 >/dev/null 2>&1

    openssl req -new -x509 -days 365 \
        -key "${CERT_DIR}/key.pem" \
        -out "${CERT_DIR}/cert.pem" \
        -subj "/C=US/ST=State/L=City/O=V2Ray/CN=${DOMAIN}" \
        >/dev/null 2>&1

    chmod 600 "${CERT_DIR}/key.pem"
    chmod 644 "${CERT_DIR}/cert.pem"

    if [[ -f "${CERT_DIR}/cert.pem" && -f "${CERT_DIR}/key.pem" ]]; then
        SSL_TYPE="selfsigned"
        echo -e "${GREEN}[✓] Certificado autofirmado generado para ${DOMAIN}.${NC}"
        return 0
    fi

    echo -e "${RED}[!] No se pudo generar el certificado.${NC}"
    return 1
}

install_letsencrypt() {
    echo -e "${YELLOW}[!] El dominio debe apuntar a ${DOMAIN}.${NC}"
    echo -e "${YELLOW}[!] El puerto 80 debe estar disponible.${NC}"

    read -r -p "¿Continuar? (s/n): " answer
    [[ ! "$answer" =~ ^[Ss]$ ]] && return 1

    if ! certbot certonly \
        --standalone \
        -d "$DOMAIN" \
        --non-interactive \
        --agree-tos \
        --register-unsafely-without-email; then
        return 1
    fi

    if [[ ! -f "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" ]]; then
        return 1
    fi

    mkdir -p "$CERT_DIR"

    cp "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" \
        "${CERT_DIR}/cert.pem"

    cp "/etc/letsencrypt/live/${DOMAIN}/privkey.pem" \
        "${CERT_DIR}/key.pem"

    chmod 600 "${CERT_DIR}/key.pem"
    chmod 644 "${CERT_DIR}/cert.pem"

    SSL_TYPE="letsencrypt"
    echo -e "${GREEN}[✓] Certificado Let's Encrypt instalado para ${DOMAIN}.${NC}"
}

setup_tls() {
    header

    echo -e "${WHITE}TIPO DE CERTIFICADO TLS${NC}"
    echo
    echo -e "${YELLOW}1.${NC} Let's Encrypt"
    echo -e "${YELLOW}2.${NC} Autofirmado"
    echo

    read_option tls_option "Selecciona una opción [1-2]: "

    case "$tls_option" in
        1)
            if is_ip_address "$DOMAIN"; then
                echo -e "${YELLOW}[!] Let's Encrypt no funciona con direcciones IP.${NC}"
                echo -e "${YELLOW}[*] Se utilizará un certificado autofirmado.${NC}"
                generate_self_signed
            elif ! install_letsencrypt; then
                echo -e "${YELLOW}[!] Se utilizará un certificado autofirmado.${NC}"
                generate_self_signed
            fi
            ;;
        2|*)
            generate_self_signed
            ;;
    esac
}

ask_basic_config() {
    get_server_ip

    read_value DOMAIN \
        "Dominio o IP del servidor [${SERVER_IP}]: " \
        "$SERVER_IP"

    read_value PORT \
        "Puerto [443]: " \
        "443"

    while ! validate_port "$PORT"; do
        echo -e "${RED}[!] Puerto inválido. Usa un valor entre 1 y 65535.${NC}"
        read_value PORT "Puerto [443]: " "443"
    done
}

select_protocol() {
    header

    echo -e "${WHITE}SELECCIONA EL PROTOCOLO${NC}"
    echo
    echo -e "${YELLOW}1.${NC} VMess"
    echo -e "${YELLOW}2.${NC} VLESS"
    echo -e "${YELLOW}3.${NC} Trojan"
    echo -e "${YELLOW}4.${NC} Shadowsocks"
    echo -e "${YELLOW}5.${NC} SOCKS5"
    echo -e "${YELLOW}6.${NC} Volver"
    echo

    read_option protocol_option "Selecciona una opción [1-6]: "

    case "$protocol_option" in
        1) PROTOCOL="vmess" ;;
        2) PROTOCOL="vless" ;;
        3) PROTOCOL="trojan" ;;
        4) PROTOCOL="shadowsocks" ;;
        5) PROTOCOL="socks" ;;
        6) return 1 ;;
        *)
            echo -e "${RED}[!] Opción inválida.${NC}"
            return 1
            ;;
    esac

    return 0
}

select_transport() {
    header

    echo -e "${WHITE}SELECCIONA EL TRANSPORTE PARA ${PROTOCOL^^}${NC}"
    echo
    echo -e "${YELLOW}1.${NC} TCP sin TLS"
    echo -e "${YELLOW}2.${NC} TCP + TLS"
    echo -e "${YELLOW}3.${NC} WebSocket sin TLS"
    echo -e "${YELLOW}4.${NC} WebSocket + TLS"
    echo -e "${YELLOW}5.${NC} gRPC sin TLS"
    echo -e "${YELLOW}6.${NC} gRPC + TLS"
    echo

    read_option transport_option "Selecciona una opción [1-6]: "

    case "$transport_option" in
        1)
            TRANSPORT="tcp"
            SECURITY="none"
            ;;
        2)
            TRANSPORT="tcp"
            SECURITY="tls"
            ;;
        3)
            TRANSPORT="ws"
            SECURITY="none"
            ;;
        4)
            TRANSPORT="ws"
            SECURITY="tls"
            ;;
        5)
            TRANSPORT="grpc"
            SECURITY="none"
            ;;
        6)
            TRANSPORT="grpc"
            SECURITY="tls"
            ;;
        *)
            TRANSPORT="tcp"
            SECURITY="none"
            ;;
    esac

    if [[ "$TRANSPORT" == "ws" ]]; then
        read_value PATH_WS \
            "Ruta WebSocket [/ray]: " \
            "/ray"

        [[ "$PATH_WS" != /* ]] && PATH_WS="/${PATH_WS}"

        echo
        echo -e "${CYAN}El Host WebSocket puede ser diferente del servidor.${NC}"
        echo -e "${CYAN}Ejemplo: servidor 1.2.3.4 y Host cdn.ejemplo.com${NC}"

        read_value WS_HOST \
            "Dominio Host WebSocket [${DOMAIN}]: " \
            "$DOMAIN"
    else
        PATH_WS="/"
        WS_HOST=""
    fi

    if [[ "$TRANSPORT" == "grpc" ]]; then
        read_value SERVICE_NAME \
            "Service Name gRPC [grpc]: " \
            "grpc"
    else
        SERVICE_NAME="grpc"
    fi

    if [[ "$SECURITY" == "tls" ]]; then
        setup_tls
    else
        SSL_TYPE="none"
    fi
}

write_base_config() {
    cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${PORT},
      "protocol": "${PROTOCOL}",
      "settings": {},
      "streamSettings": {
        "network": "${TRANSPORT}",
        "security": "${SECURITY}"
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "settings": {}
    }
  ]
}
EOF
}

add_client_settings() {
    python3 - "$CONFIG_FILE" "$PROTOCOL" "$UUID" "$PASSWORD" <<'PY'
import json
import sys

config_file = sys.argv[1]
protocol = sys.argv[2]
uuid = sys.argv[3]
password = sys.argv[4]

with open(config_file, encoding="utf-8") as file:
    config = json.load(file)

settings = config["inbounds"][0]["settings"]

if protocol in ("vmess", "vless"):
    settings["clients"] = [{"id": uuid}]
    settings["decryption"] = "none"

if protocol == "trojan":
    settings["clients"] = [{"password": password}]

if protocol == "socks":
    settings["auth"] = "noauth"
    settings["udp"] = True

with open(config_file, "w", encoding="utf-8") as file:
    json.dump(config, file, indent=2)
PY
}

add_stream_settings() {
    python3 - "$CONFIG_FILE" "$TRANSPORT" "$SECURITY" "$PATH_WS" "$WS_HOST" "$SERVICE_NAME" "$CERT_DIR" <<'PY'
import json
import sys

config_file = sys.argv[1]
transport = sys.argv[2]
security = sys.argv[3]
path_ws = sys.argv[4]
ws_host = sys.argv[5]
service_name = sys.argv[6]
cert_dir = sys.argv[7]

with open(config_file, encoding="utf-8") as file:
    config = json.load(file)

stream = config["inbounds"][0]["streamSettings"]

if transport == "ws":
    stream["wsSettings"] = {
        "path": path_ws,
        "headers": {
            "Host": ws_host
        }
    }

if transport == "grpc":
    stream["grpcSettings"] = {
        "serviceName": service_name
    }

if security == "tls":
    stream["tlsSettings"] = {
        "serverName": ws_host if transport == "ws" else "",
        "certificates": [
            {
                "certificateFile": f"{cert_dir}/cert.pem",
                "keyFile": f"{cert_dir}/key.pem"
            }
        ]
    }

with open(config_file, "w", encoding="utf-8") as file:
    json.dump(config, file, indent=2)
PY
}

generate_config() {
    mkdir -p "$INSTALL_DIR"

    if [[ "$PROTOCOL" == "shadowsocks" ]]; then
        cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${PORT},
      "protocol": "shadowsocks",
      "settings": {
        "method": "${METHOD}",
        "password": "${PASSWORD}",
        "network": "tcp,udp"
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "settings": {}
    }
  ]
}
EOF
        return 0
    fi

    if [[ "$PROTOCOL" == "socks" ]]; then
        TRANSPORT="tcp"
        SECURITY="none"
        write_base_config
        add_client_settings
        return 0
    fi

    write_base_config
    add_client_settings
    add_stream_settings
}

generate_link() {
    local link
    local encoded_path
    local encoded_host
    local encoded_service
    local tls_value=""
    local vmess_json
    local params=""

    case "$PROTOCOL" in
        vmess)
            [[ "$SECURITY" == "tls" ]] && tls_value="tls"

            vmess_json="{\"v\":\"2\",\"ps\":\"VMess-${DOMAIN}\",\"add\":\"${DOMAIN}\",\"port\":\"${PORT}\",\"id\":\"${UUID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"${TRANSPORT}\",\"type\":\"none\",\"host\":\"${WS_HOST}\",\"path\":\"${PATH_WS}\",\"tls\":\"${tls_value}\",\"sni\":\"${DOMAIN}\",\"serviceName\":\"${SERVICE_NAME}\"}"

            link="vmess://$(encode_base64 "$vmess_json")"
            ;;

        vless)
            params="encryption=none"

            if [[ "$TRANSPORT" == "ws" ]]; then
                encoded_path=$(url_encode "$PATH_WS")
                encoded_host=$(url_encode "$WS_HOST")
                params="${params}&type=ws&path=${encoded_path}&host=${encoded_host}"
            elif [[ "$TRANSPORT" == "grpc" ]]; then
                encoded_service=$(url_encode "$SERVICE_NAME")
                params="${params}&type=grpc&serviceName=${encoded_service}"
            else
                params="${params}&type=tcp"
            fi

            if [[ "$SECURITY" == "tls" ]]; then
                params="${params}&security=tls&sni=$(url_encode "$DOMAIN")"

                if [[ "$SSL_TYPE" == "selfsigned" ]]; then
                    params="${params}&allowInsecure=1"
                fi
            fi

            link="vless://${UUID}@${DOMAIN}:${PORT}?${params}#VLESS-${DOMAIN}"
            ;;

        trojan)
            if [[ "$TRANSPORT" == "ws" ]]; then
                encoded_path=$(url_encode "$PATH_WS")
                encoded_host=$(url_encode "$WS_HOST")
                params="type=ws&path=${encoded_path}&host=${encoded_host}"
            elif [[ "$TRANSPORT" == "grpc" ]]; then
                encoded_service=$(url_encode "$SERVICE_NAME")
                params="type=grpc&serviceName=${encoded_service}"
            else
                params="type=tcp"
            fi

            if [[ "$SECURITY" == "tls" ]]; then
                params="${params}&security=tls&sni=$(url_encode "$DOMAIN")"

                if [[ "$SSL_TYPE" == "selfsigned" ]]; then
                    params="${params}&allowInsecure=1"
                fi
            fi

            link="trojan://${PASSWORD}@${DOMAIN}:${PORT}?${params}#Trojan-${DOMAIN}"
            ;;

        shadowsocks)
            local ss_data="${METHOD}:${PASSWORD}@${DOMAIN}:${PORT}"
            link="ss://$(encode_base64 "$ss_data")#SS-${DOMAIN}"
            ;;

        socks)
            link="socks5://${DOMAIN}:${PORT}#SOCKS5-${DOMAIN}"
            ;;
    esac

    printf '%s\n' "$link"
}

validate_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}[!] No existe ${CONFIG_FILE}.${NC}"
        return 1
    fi

    if [[ ! -x "${INSTALL_DIR}/v2ray" ]]; then
        echo -e "${RED}[!] No existe el ejecutable de V2Ray.${NC}"
        return 1
    fi

    if ! "${INSTALL_DIR}/v2ray" test -config "$CONFIG_FILE"; then
        echo -e "${RED}[!] La configuración contiene errores.${NC}"
        return 1
    fi

    echo -e "${GREEN}[✓] Configuración válida.${NC}"
}

restart_service() {
    systemctl daemon-reload

    if ! systemctl restart v2ray; then
        echo -e "${RED}[!] V2Ray no pudo iniciar.${NC}"
        journalctl -u v2ray -n 30 --no-pager
        return 1
    fi

    sleep 2

    if systemctl is-active --quiet v2ray; then
        echo -e "${GREEN}[✓] V2Ray está activo en el puerto ${PORT}.${NC}"
        return 0
    fi

    echo -e "${RED}[!] V2Ray no está activo.${NC}"
    journalctl -u v2ray -n 30 --no-pager
    return 1
}

show_connection_data() {
    local link="$1"

    echo
    echo -e "${MAGENTA}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${GREEN}✅ CONFIGURACIÓN GENERADA${NC}"
    echo -e "${MAGENTA}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${CYAN}${link}${NC}"
    echo -e "${MAGENTA}═══════════════════════════════════════════════════════════════${NC}"
    echo
    echo -e "${WHITE}Datos de conexión:${NC}"
    echo -e "  Protocolo       : ${PROTOCOL^^}"
    echo -e "  Servidor        : ${DOMAIN}"
    echo -e "  Puerto          : ${PORT}"

    if [[ "$PROTOCOL" != "shadowsocks" && "$PROTOCOL" != "socks" ]]; then
        echo -e "  Transporte      : ${TRANSPORT}"
        echo -e "  Seguridad       : ${SECURITY}"
    fi

    if [[ "$PROTOCOL" == "vmess" || "$PROTOCOL" == "vless" ]]; then
        echo -e "  UUID            : ${UUID}"
    fi

    if [[ "$PROTOCOL" == "trojan" ]]; then
        echo -e "  Contraseña      : ${PASSWORD}"
    fi

    if [[ "$PROTOCOL" == "shadowsocks" ]]; then
        echo -e "  Método          : ${METHOD}"
        echo -e "  Contraseña      : ${PASSWORD}"
    fi

    if [[ "$TRANSPORT" == "ws" ]]; then
        echo -e "  Path WebSocket  : ${PATH_WS}"
        echo -e "  Host WebSocket  : ${WS_HOST}"
    fi

    if [[ "$TRANSPORT" == "grpc" ]]; then
        echo -e "  Service Name    : ${SERVICE_NAME}"
    fi

    if [[ "$SECURITY" == "tls" ]]; then
        echo -e "  Certificado TLS : ${SSL_TYPE}"

        if [[ "$SSL_TYPE" == "selfsigned" ]]; then
            echo
            echo -e "${YELLOW}[!] Certificado autofirmado.${NC}"
            echo -e "${YELLOW}[!] Activa Allow insecure en el cliente.${NC}"
        fi
    fi
}

configure_protocol() {
    select_protocol || return

    ask_basic_config

    case "$PROTOCOL" in
        vmess|vless)
            UUID=$(generate_uuid)
            select_transport
            ;;

        trojan)
            read_value PASSWORD \
                "Contraseña Trojan [automática]: " \
                "$(generate_password)"
            select_transport
            ;;

        shadowsocks)
            read_value PASSWORD \
                "Contraseña Shadowsocks [automática]: " \
                "$(generate_password)"

            read_value METHOD \
                "Método de cifrado [aes-256-gcm]: " \
                "aes-256-gcm"

            TRANSPORT="tcp"
            SECURITY="none"
            ;;

        socks)
            TRANSPORT="tcp"
            SECURITY="none"
            ;;
    esac

    generate_config

    if ! validate_config; then
        return 1
    fi

    local link
    link=$(generate_link)

    if ! restart_service; then
        return 1
    fi

    show_connection_data "$link"
}

edit_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}[!] No existe config.json.${NC}"
        return
    fi

    if command -v nano >/dev/null 2>&1; then
        nano "$CONFIG_FILE"
    else
        vi "$CONFIG_FILE"
    fi
}

start_v2ray() {
    systemctl start v2ray
    systemctl status v2ray --no-pager
}

stop_v2ray() {
    systemctl stop v2ray
    echo -e "${GREEN}[✓] V2Ray detenido.${NC}"
}

restart_v2ray() {
    systemctl restart v2ray
    systemctl status v2ray --no-pager
}

status_v2ray() {
    systemctl status v2ray --no-pager
}

logs_v2ray() {
    journalctl -u v2ray -f
}

uninstall_v2ray() {
    read -r -p "¿Desinstalar V2Ray completamente? (s/n): " answer
    [[ ! "$answer" =~ ^[Ss]$ ]] && return

    systemctl stop v2ray 2>/dev/null || true
    systemctl disable v2ray 2>/dev/null || true
    rm -rf "$INSTALL_DIR"
    rm -f "$SERVICE_FILE"
    systemctl daemon-reload

    echo -e "${GREEN}[✓] V2Ray desinstalado.${NC}"
}

show_main_menu() {
    header

    echo -e "${WHITE}MENÚ PRINCIPAL${NC}"
    echo
    echo -e "${YELLOW}1.${NC} Configurar protocolo"
    echo -e "${YELLOW}2.${NC} Editar configuración"
    echo -e "${YELLOW}3.${NC} Iniciar V2Ray"
    echo -e "${YELLOW}4.${NC} Detener V2Ray"
    echo -e "${YELLOW}5.${NC} Reiniciar V2Ray"
    echo -e "${YELLOW}6.${NC} Ver estado"
    echo -e "${YELLOW}7.${NC} Ver logs"
    echo -e "${YELLOW}8.${NC} Desinstalar V2Ray"
    echo -e "${YELLOW}9.${NC} Salir"
    echo
    echo -e "${BLUE}═══════════════════════════════════════════════════════════════${NC}"
}

main() {
    require_root

    if [[ ! -x "${INSTALL_DIR}/v2ray" ]]; then
        echo -e "${YELLOW}[!] V2Ray no está instalado.${NC}"
        read -r -p "¿Instalar ahora? (s/n): " answer

        if [[ "$answer" =~ ^[Ss]$ ]]; then
            install_v2ray || exit 1
        else
            exit 0
        fi
    fi

    while true; do
        show_main_menu
        read_option main_option "Selecciona una opción [1-9]: "

        case "$main_option" in
            1)
                configure_protocol
                pause_screen
                ;;
            2)
                edit_config
                pause_screen
                ;;
            3)
                start_v2ray
                pause_screen
                ;;
            4)
                stop_v2ray
                pause_screen
                ;;
            5)
                restart_v2ray
                pause_screen
                ;;
            6)
                status_v2ray
                pause_screen
                ;;
            7)
                logs_v2ray
                ;;
            8)
                uninstall_v2ray
                pause_screen
                ;;
            9)
                echo -e "${GREEN}¡Hasta luego!${NC}"
                exit 0
                ;;
            *)
                echo -e "${RED}[!] Opción inválida.${NC}"
                sleep 1
                ;;
        esac
    done
}

main
