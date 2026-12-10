#!/usr/bin/env bash
set -euo pipefail

# Skrypt startowy Factory: cel jedynej reguły sudo Maestro
# (sudo -n -u factory /usr/local/lib/factory-serwer/start-factory.sh [<id polecenia>]).
#
# Bez argumentu: zakłada sesję tmux "factory" z powłoką w folderze laboratorium (poza trybem użytkownika z pliku
# roota /var/lib/factory-serwer/tryb i gdy laboratorium jest), inaczej w folderze domowym, gdy sesji nie ma.
# Kod 0: sesja "factory" istnieje po przebiegu. Kod 1: inne konto niż factory albo sesja nie powstała.
#
# Z jednym argumentem <id wiadomości> (wzorzec RRRRMMDD-GGMMSS-xxxx): przekazuje sesji głównej Factory
# wiadomość Maestro z pliku /var/lib/factory-serwer/skrzynka/<id>.json (folder i zwykły tekst).
# Sprawdzenie (pola, folder, właściciel i prawa pliku) robi skrzynka.py sprawdz, zanim cokolwiek ruszy;
# turę claude -p w folderze wiadomości uruchamia skrzynka.py wykonaj w usłudze systemd-run --user konta
# factory i skrypt wraca od razu. Koniec pracy to zawsze plik /var/lib/factory-serwer/wyniki/<id>.json.
# Kod 0: usługa wystartowała. Kod 1: inne konto niż factory albo usługa nie wystartowała.
# Kod 2: zły identyfikator, odmowa skrzynka.py sprawdz albo inna liczba argumentów.
#
# Z argumentami przerwij <folder> <change-id> (mala-zmiana-jednym-ciagiem, K2): przerywa budowę zmiany sygnałem
# SIGINT do żywego autopilota tej zmiany w folderze laboratorium albo projektu (przerwij_autopilota niżej); autopilot
# zapisuje stan z przerwanie: SIGINT i kończy wywołanie kodem 1. Kod 0: sygnał wysłany. Kod 1: inne konto niż
# factory. Kod 2: zły folder albo change-id, brak pliku stanu albo żywego autopilota tej zmiany.

# przerwij_autopilota <folder> <change-id> <laboratorium> <folder projektów>: SIGINT do procesu z pola pid pliku
# <folder>/.autopilot-local/<change-id>/stan.json, gdy <folder> to <laboratorium> albo <folder projektów>/<projekt>
# (bez dowiązań), change-id ma kształt identyfikatora zmiany, a /proc/<pid>/cmdline to autopilot.py tej zmiany
# (change-id, --start dla start-projektu, --wdrazamy dla przebiegu „Wdrażamy” i poprawki) i proces działa w <folder>.
# Kod 0: sygnał wysłany; kod 2 z powodem na stderr w każdym innym przypadku.
przerwij_autopilota() {
  /usr/bin/python3 -I - "$@" <<'PY'
import json, os, re, signal, sys

folder, cid, lab, projekty = sys.argv[1:5]


def odmowa(tekst):
    print(f"start-factory.sh przerwij: {tekst}", file=sys.stderr)
    sys.exit(2)


projekt = re.fullmatch(re.escape(projekty.rstrip("/")) + r"/[a-z][a-z0-9]*(-[a-z0-9]+)*", folder)
if folder != lab and not projekt:
    odmowa(f"folder {folder!r} to nie {lab} ani {projekty}/<projekt>")
if os.path.realpath(folder) != folder or not os.path.isdir(folder):
    odmowa(f"folder {folder} nie istnieje albo prowadzi przez dowiązanie")
if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]*", cid):
    odmowa(f"change-id {cid!r} nie ma kształtu identyfikatora zmiany")
stan = os.path.join(folder, ".autopilot-local", cid, "stan.json")
try:
    with open(stan, encoding="utf-8") as plik:
        pid = json.load(plik).get("pid")
except (OSError, ValueError, AttributeError) as blad:
    odmowa(f"nie mogę przeczytać pliku stanu {stan}: {blad}")
if not isinstance(pid, int) or isinstance(pid, bool) or pid <= 0:
    odmowa(f"plik stanu {stan} nie ma pid żywego autopilota, więc budowa zmiany {cid} nie trwa")
try:
    with open(f"/proc/{pid}/cmdline", "rb") as plik:
        argumenty = [a.decode("utf-8", "replace") for a in plik.read().split(b"\0") if a]
    cwd = os.readlink(f"/proc/{pid}/cwd")
except OSError:
    odmowa(f"proces {pid} z pliku stanu {stan} nie żyje, więc budowa zmiany {cid} nie trwa")
skrypt = next((i for i, a in enumerate(argumenty) if os.path.basename(a) == "autopilot.py"), None)
reszta = argumenty[skrypt + 1:] if skrypt is not None else []
tej_zmiany = (cid in reszta or (cid == "start-projektu" and "--start" in reszta)
              or any(a == "--wdrazamy" or a.startswith("--wdrazamy=") for a in reszta))
if skrypt is None or not tej_zmiany or not (cwd == folder or cwd.startswith(folder + "/")):
    odmowa(f"proces {pid} z pliku stanu {stan} to nie autopilot zmiany {cid} w {folder}, więc sygnał nie poszedł")
try:
    os.kill(pid, signal.SIGINT)
except OSError as blad:
    odmowa(f"sygnał do procesu {pid} nie poszedł: {blad}")
print(f"przerwano budowę zmiany {cid} w {folder}: SIGINT do autopilota (proces {pid})")
PY
}

# poprawny_id <id>: identyfikator polecenia według stałego wzorca, w locale C (zakresy liter bez wyjątków).
poprawny_id() {
  local LC_ALL=C
  [[ "$1" =~ ^[0-9]{8}-[0-9]{6}-[a-z0-9]{4}$ ]]
}

# folder_sesji <plik trybu> <laboratorium> <dom>: folder sesji tmux. Laboratorium, gdy treść pliku trybu roota to nie
# uzytkownik (autor, brak pliku albo błąd odczytu) i folder laboratorium jest; inaczej folder domowy konta.
folder_sesji() {
  local tryb
  tryb=$(cat -- "$1" 2> /dev/null) || tryb=""
  if [ "$tryb" != uzytkownik ] && [ -d "$2" ]; then
    printf '%s\n' "$2"
  else
    printf '%s\n' "$3"
  fi
}

if [ "$(id -un)" != "factory" ]; then
  echo "start-factory.sh: uruchom jako konto factory (sudo -n -u factory $0)." >&2
  exit 1
fi

if [ "$#" -gt 1 ] && ! { [ "$#" -eq 3 ] && [ "$1" = przerwij ]; }; then
  echo "start-factory.sh: skrypt przyjmuje najwyżej jeden argument: identyfikator polecenia ze skrzynki, albo" \
    "przerwij <folder> <change-id>." >&2
  exit 2
fi

# sudo resetuje środowisko, więc skrypt ustawia je sam.
export HOME=/home/factory
export PATH="/home/factory/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
umask 022

if [ "$#" -eq 3 ]; then
  przerwij_autopilota "$2" "$3" /home/factory/fabryka /home/factory/projekty
  exit $?
fi

if [ "$#" -eq 1 ]; then
  if ! poprawny_id "$1"; then
    echo "start-factory.sh: identyfikator polecenia nie pasuje do wzorca RRRRMMDD-GGMMSS-xxxx." >&2
    exit 2
  fi
  # Odmowa przed uruchomieniem czegokolwiek: zły format, folder spoza listy, dowiązanie, pusty tekst, zły
  # właściciel albo prawa pliku.
  if ! /usr/bin/python3 /usr/local/lib/factory-serwer/skrzynka.py sprawdz "$1"; then
    exit 2
  fi
  # Praca w menedżerze użytkownika factory, a nie w grupie procesów maestro.service, z której przychodzi
  # sudo: restart usługi Maestro jej nie przerywa. Treść polecenia nie przechodzi przez powłokę.
  export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  if systemd-run --user --quiet --collect --unit="factory-polecenie-$1" \
    /usr/bin/python3 /usr/local/lib/factory-serwer/skrzynka.py wykonaj "$1"; then
    exit 0
  fi
  echo "start-factory.sh: usługa factory-polecenie-$1 nie wystartowała." >&2
  exit 1
fi

FOLDER=$(folder_sesji /var/lib/factory-serwer/tryb /home/factory/fabryka "$HOME")
cd "$FOLDER"

if ! tmux has-session -t factory 2>/dev/null; then
  # Serwer tmux startuje w menedżerze użytkownika factory (linger włącza instalator), a nie w grupie
  # procesów usługi Maestro, z której przychodzi sudo: restart maestro.service go nie zabija.
  # Usługa przejściowa, nie --scope: konto nie może przenieść procesu z grupy usługi systemowej.
  export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  systemd-run --user --quiet --collect -p Type=forking \
    /usr/bin/tmux new-session -d -s factory -c "$FOLDER"
fi

if tmux has-session -t factory 2>/dev/null; then
  exit 0
fi
echo "start-factory.sh: sesja tmux factory nie powstała." >&2
exit 1
