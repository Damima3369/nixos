#!/usr/bin/env bash
set -euo pipefail

# Настройки по умолчанию
REMOTE="origin"
ACTION="switch"
FORCE_GIT=false
NO_SUDO=false
DO_UPDATE=false
FORCE_PROXY=false
RETRIES=3
HOST="acemagic-s1"
BRANCH=""
PROXY_URL="${REBUILD_PROXY:-socks5h://127.0.0.1:2080}"
EXTRA_ARGS=()

PROXY_DROPIN_DIR="/run/systemd/system/nix-daemon.service.d"
PROXY_DROPIN_FILE="${PROXY_DROPIN_DIR}/99-rebuild-proxy.conf"
PROXY_ACTIVE=false

usage() {
  cat <<EOF
Использование: $0 [опции скрипта] [любые флаги для nixos-rebuild]

Опции скрипта:
  -b, --branch <branch>   имя ветки (по умолчанию — текущая)
  -a, --action <type>     switch | boot | test | build | dry-run | iso (по умолчанию: switch)
  -u, --update            выполнить 'nix flake update' перед сборкой
  -r, --retries <N>       кол-во попыток при ошибке сборки (по умолчанию: 3)
  -p, --proxy             сразу использовать прокси с первой попытки
      --proxy-url <url>   адрес прокси (по умолчанию: ${PROXY_URL})
      --host <name>       имя хоста в flake.nix (по умолчанию: acemagic-s1)
      --remote <name>     git remote (по умолчанию: origin)
      --no-sudo           не использовать sudo
      --force-git         автоматически делать hard reset при конфликтах
  -h, --help              показать справку

Примеры:
  rebuild                                   # сборка напрямую; при сбое — повтор через SOCKS5
  rebuild -u -a boot                        # обновить flake.lock и собрать под перезагрузку
  rebuild -p -u                             # сразу с первой попытки пойти через прокси
  rebuild --proxy-url socks5h://127.0.0.1:1080
EOF
  exit 0
}

# --- ФУНКЦИИ РАБОТЫ С ПРОКСИ ---
proxy_is_reachable() {
  [ -z "$PROXY_URL" ] && return 1
  local host_port="${PROXY_URL#*://}"
  host_port="${host_port##*@}"
  host_port="${host_port%%/*}"
  local host="${host_port%:*}"
  local port="${host_port##*:}"

  [ -n "$host" ] && [ -n "$port" ] || return 1
  timeout 2 bash -c "exec 3<>/dev/tcp/${host}/${port}" 2>/dev/null
}

enable_proxy() {
  [ "$PROXY_ACTIVE" = true ] && return 0

  if ! proxy_is_reachable; then
    echo "⚠️  Прокси ${PROXY_URL} недоступен (порт не отвечает), продолжаю без него." >&2
    return 1
  fi

  echo "🌐 Включаю временный прокси (${PROXY_URL}) для nix-daemon..."
  local sudo_cmd=()
  [ "$EUID" -ne 0 ] && sudo_cmd=(sudo)

  "${sudo_cmd[@]}" mkdir -p "$PROXY_DROPIN_DIR"
  "${sudo_cmd[@]}" tee "$PROXY_DROPIN_FILE" >/dev/null <<EOF
[Service]
Environment="http_proxy=${PROXY_URL}"
Environment="https_proxy=${PROXY_URL}"
Environment="all_proxy=${PROXY_URL}"
Environment="HTTP_PROXY=${PROXY_URL}"
Environment="HTTPS_PROXY=${PROXY_URL}"
Environment="ALL_PROXY=${PROXY_URL}"
EOF

  "${sudo_cmd[@]}" systemctl daemon-reload
  "${sudo_cmd[@]}" systemctl restart nix-daemon
  PROXY_ACTIVE=true
}

cleanup_proxy() {
  if [ "$PROXY_ACTIVE" = true ]; then
    echo "🧹 Отключаю временный прокси и возвращаю nix-daemon в штатный режим..."
    local sudo_cmd=()
    [ "$EUID" -ne 0 ] && sudo_cmd=(sudo)
    "${sudo_cmd[@]}" rm -f "$PROXY_DROPIN_FILE" || true
    "${sudo_cmd[@]}" systemctl daemon-reload || true
    "${sudo_cmd[@]}" systemctl restart nix-daemon || true
    PROXY_ACTIVE=false
  fi
}

trap cleanup_proxy EXIT

# Парсинг аргументов
while [ $# -gt 0 ]; do
  case "$1" in
    -a|--action)  ACTION="$2"; shift 2 ;;
    -r|--retries) RETRIES="$2"; shift 2 ;;
    -p|--proxy)   FORCE_PROXY=true; shift ;;
    --proxy-url)  PROXY_URL="$2"; shift 2 ;;
    --host)       HOST="$2"; shift 2 ;;
    --remote)     REMOTE="$2"; shift 2 ;;
    --no-sudo)    NO_SUDO=true; shift ;;
    --force-git)  FORCE_GIT=true; shift ;;
    -u|--update)  DO_UPDATE=true; shift ;;
    -b|--branch)  BRANCH="$2"; shift 2 ;;
    -h|--help)    usage ;;
    --)           shift; EXTRA_ARGS+=("$@"); break ;;
    *)            EXTRA_ARGS+=("$1"); shift ;;
  esac
done

# Переходим в корень git-репозитория
SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname "$SCRIPT_PATH")"
FLAKE_PATH="$(git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || echo "$SCRIPT_DIR")"

if [ ! -f "${FLAKE_PATH}/flake.nix" ]; then
  echo "Ошибка: flake.nix не найден в ${FLAKE_PATH}." >&2
  exit 2
fi

cd "${FLAKE_PATH}"

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  echo "Ошибка: ${FLAKE_PATH} не является git-репозиторием." >&2
  exit 3
fi

CURRENT_BRANCH="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || git rev-parse --abbrev-ref HEAD)"
BRANCH="${BRANCH:-$CURRENT_BRANCH}"

# --- ПРОВЕРКА ЛОКАЛЬНЫХ ИЗМЕНЕНИЙ ---
LOCAL_CHANGES=false
if [ -n "$(git status --porcelain)" ]; then
  LOCAL_CHANGES=true
fi

SHOULD_SYNC=false
if [ "$LOCAL_CHANGES" = true ]; then
  if [ "$FORCE_GIT" = true ]; then
    SHOULD_SYNC=true
  else
    echo "⚠️  Обнаружены локальные правки или новые файлы в репозитории."
    read -r -p "Стянуть обновления из облака перед сборкой? [д/Н]: " ans
    ans="$(printf '%s' "${ans:-}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
    case "$ans" in
      д|да|y|yes) SHOULD_SYNC=true ;;
      *) echo ">>> Облако игнорируем, собираем локальные наработки..." ;;
    esac
  fi
else
  SHOULD_SYNC=true
fi

# --- СИНХРОНИЗАЦИЯ С GIT ---
if [ "$SHOULD_SYNC" = true ]; then
  if [ "$LOCAL_CHANGES" = true ]; then
    echo ">>> Подключаюсь к ${REMOTE}..."
    if git fetch "${REMOTE}" --prune; then
      do_reset=false
      if [ "$FORCE_GIT" = true ]; then
        do_reset=true
      else
        echo "❌ Для чистой синхронизации локальные правки будут стёрты (hard reset)."
        read -r -p "Уверены, что хотите затереть локальные изменения? [д/Н]: " confirm
        [[ "${confirm:-}" =~ ^[yYдД]$ ]] && do_reset=true
      fi

      if [ "$do_reset" = true ]; then
        [ "$CURRENT_BRANCH" != "$BRANCH" ] && git checkout "${BRANCH}"
        git reset --hard "${REMOTE}/${BRANCH}"
      else
        echo ">>> Отмена сброса: собираю локальную версию."
      fi
    else
      echo "⚠️  Не удалось достучаться до ${REMOTE} — собираю локальную версию."
    fi
  else
    echo ">>> Проверяю обновления в ${REMOTE}..."
    if git fetch "${REMOTE}" --prune 2>/dev/null; then
      [ "$CURRENT_BRANCH" != "$BRANCH" ] && git checkout "${BRANCH}"
      BEFORE_HEAD="$(git rev-parse HEAD)"
      if git merge --ff-only "${REMOTE}/${BRANCH}" >/dev/null 2>&1; then
        AFTER_HEAD="$(git rev-parse HEAD)"
        if [ "$BEFORE_HEAD" != "$AFTER_HEAD" ]; then
          echo "✨ Подтянуты новые коммиты из ${REMOTE}/${BRANCH}!"
        else
          echo "ℹ️  Локальная ветка уже актуальна."
        fi
      else
        echo "⚠️  Автоматический fast-forward невозможен. Собираю текущую копию."
      fi
    else
      echo "⚠️  Нет связи с ${REMOTE}. Собираю локальную версию."
    fi
  fi
fi

# Регистрируем новые файлы для Flakes
git add -N . 2>/dev/null || true

# Опциональное обновление flake.lock (с фолбэком на прокси)
if [ "$DO_UPDATE" = true ]; then
  echo ">>> Обновляю flake.lock..."
  if [ "$FORCE_PROXY" = true ] && proxy_is_reachable; then
    ALL_PROXY="$PROXY_URL" HTTP_PROXY="$PROXY_URL" HTTPS_PROXY="$PROXY_URL" nix flake update
  else
    if ! nix flake update; then
      echo "⚠️  Не удалось обновить flake.lock напрямую, пробую через прокси (${PROXY_URL})..."
      if proxy_is_reachable; then
        ALL_PROXY="$PROXY_URL" HTTP_PROXY="$PROXY_URL" HTTPS_PROXY="$PROXY_URL" nix flake update
      else
        echo "❌ Прокси недоступен, обновление flake.lock не удалось." >&2
        exit 5
      fi
    fi
  fi
fi

echo ">>> Текущий коммит-база:"
git --no-pager log -1 --oneline

# --- ПОДГОТОВКА КОМАНДЫ СБОРКИ ---
FLAKE_REF=".#${HOST}"
SUDO_PREFIX=()
if [ "$NO_SUDO" = false ] && [ "$EUID" -ne 0 ]; then
  SUDO_PREFIX=(sudo)
fi

OLD_SYSTEM="$(readlink -f /run/current-system 2>/dev/null || true)"

case "$ACTION" in
  dry-run)
    echo "${SUDO_PREFIX[*]} nixos-rebuild switch --flake ${FLAKE_REF} ${EXTRA_ARGS[*]}"
    exit 0
    ;;
  iso)
    CMD=(nix build "${FLAKE_REF}" "${EXTRA_ARGS[@]}")
    ;;
  build)
    CMD=(nixos-rebuild build --flake "${FLAKE_REF}" "${EXTRA_ARGS[@]}")
    ;;
  switch|boot|test)
    CMD=("${SUDO_PREFIX[@]}" nixos-rebuild "${ACTION}" --flake "${FLAKE_REF}" "${EXTRA_ARGS[@]}")
    ;;
  *)
    echo "Ошибка: неизвестное действие '${ACTION}'." >&2
    exit 4
    ;;
esac

# --- ЗАПУСК С АВТОПОВТОРОМ И ФОЛБЭКОМ НА ПРОКСИ ---
ATTEMPT=1
SUCCESS=false
EXIT_CODE=0

if [ "$FORCE_PROXY" = true ]; then
  enable_proxy || true
fi

while [ "$ATTEMPT" -le "$RETRIES" ]; do
  if [ "$ATTEMPT" -gt 1 ]; then
    echo "🔄 Повторная попытка ${ATTEMPT}/${RETRIES} через 3 сек..."
    sleep 3

    # Начиная со 2-й попытки пробуем включить прокси (если он ещё не включён)
    if [ "$PROXY_ACTIVE" = false ] && [ "$NO_SUDO" = false ]; then
      enable_proxy || true
    fi
  fi

  echo ">>> Запускаю (${ATTEMPT}/${RETRIES}): ${CMD[*]}"
  RUN_CMD=("${CMD[@]}")
  if [ "$PROXY_ACTIVE" = true ]; then
    # Прокидываем прокси и в клиентскую часть (на случай eval/fetch во время сборки)
    RUN_CMD=(env "ALL_PROXY=${PROXY_URL}" "HTTP_PROXY=${PROXY_URL}" "HTTPS_PROXY=${PROXY_URL}" "${CMD[@]}")
  fi

  if "${RUN_CMD[@]}"; then
    SUCCESS=true
    break
  else
    EXIT_CODE=$?
    if [ "$EXIT_CODE" -eq 130 ] || [ "$EXIT_CODE" -eq 143 ]; then
      echo "⛔ Сборка прервана пользователем." >&2
      exit "$EXIT_CODE"
    fi
    echo "⚠️  Попытка ${ATTEMPT} завершилась с ошибкой (код ${EXIT_CODE})." >&2
  fi

  ATTEMPT=$((ATTEMPT + 1))
done

if [ "$SUCCESS" = false ]; then
  echo "❌ Все попытки (${RETRIES}) исчерпаны. Сборка не удалась (код ${EXIT_CODE})." >&2
  exit "$EXIT_CODE"
fi

echo ">>> Готово! Действие '${ACTION}' выполнено успешно."

# --- DIFF ПАКЕТОВ ---
if [ "$ACTION" = "switch" ] || [ "$ACTION" = "test" ] || [ "$ACTION" = "boot" ]; then
  if [ "$ACTION" = "boot" ]; then
    NEW_SYSTEM="$(readlink -f /nix/var/nix/profiles/system 2>/dev/null || true)"
  else
    NEW_SYSTEM="$(readlink -f /run/current-system 2>/dev/null || true)"
  fi

  if [ -n "$OLD_SYSTEM" ] && [ -n "$NEW_SYSTEM" ] && [ "$OLD_SYSTEM" != "$NEW_SYSTEM" ]; then
    echo ">>> Изменения в пакетах:"
    if command -v nvd >/dev/null 2>&1; then
      nvd diff "$OLD_SYSTEM" "$NEW_SYSTEM"
    else
      nix store diff-closures "$OLD_SYSTEM" "$NEW_SYSTEM" || true
    fi
  fi
fi
