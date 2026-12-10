#!/usr/bin/env bash
set -euo pipefail

# Instalator Factory i Maestro na czysty serwer Ubuntu (Hostinger KVM 2).
# Uruchamiany jako root poleceniem z README.md: pobranie z tagu i sprawdzenie sumy SHA-256.
# Dziesięć kroków; każdy sprawdza stan przed działaniem, więc ponowne uruchomienie jest bezpieczne.
#
# Zasada bezpieczeństwa: root nie otwiera żadnej ścieżki pod /home/. Pliki kont czyta i zapisuje
# konto właściciela (sudo -u <konto> tee, cmp -, cp, rm, mkdir, find, diff, git, jq), a treść przychodzi przez
# standardowe wejście z folderu tymczasowego roota. Root zmienia tylko pliki systemu
# (/etc, /usr/local/lib/factory, /usr/local/lib/factory-serwer, /var/lib/factory-serwer, /var/log) i tryby samych
# katalogów domowych. Bez "sudo -u <konto> sh -c" i "sudo -u <konto> bash -c".
#
# Opcje: --tryb-autora (laboratorium autora Factory zostaje klonem; tryb zapisany w pliku roota) i --zestaw <plik>
# (archiwum zestawu Factory z tagu laboratorium, scripts/zestaw_factory.py, zamiast archiwum z wydania w trybie
# użytkownika).

REPO="lukeblonski/maestro-install"
WERSJA="v1.0.26"
# Suma SHA-256 pliku zestaw-factory.tar.gz wydania WERSJA, zrobionego przez scripts/zestaw_factory.py z tagu
# zestaw-<WERSJA> laboratorium; 64 zera do przypięcia przy wydaniu.
ZESTAW_SUMA="c7207af32183f6aa839599aa7cc8d20c8b5e4882311c2baa8ef469ea1889529f"

# gitleaks w jedynej wersji Factory: na koncie i w obrazie projektu (dockerfile_projektu), i suma SHA-256
# archiwum linux_x64 z oficjalnego pliku sum tego wydania (gitleaks_8.30.1_checksums.txt).
GITLEAKS_WERSJA="8.30.1"
GITLEAKS_SUMA="551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb"

# mise, menedżer wersji języków projektów konta factory, w przypiętej wersji i suma SHA-256 binarki
# mise-v2026.11.4-linux-x64 z pliku SHASUMS256.txt tego wydania (podpisanego GPG, zgodna z polem digest w API GitHuba).
# Języki instaluje potem konto factory bez roota, tylko w folderze projektu (plik mise.toml).
MISE_WERSJA="2026.11.4"
MISE_SUMA="0296d9cba9324106d4e0962bb94a2072902f3658813aeb3b09504947bb8ddc2b"

# Obraz przeglądarki do testów aplikacji, przypięty tagiem i skrótem: ten sam co IMAGE w scripts/makieta.py
# laboratorium. PRZEGLADARKA to ścieżka przeglądarki w obrazie (BROWSER w makieta.py), zależna od wersji obrazu.
# PROBA_PRZEGLADARKI to próbny plik kontroli: wypisuje w treści strony parametr state z adresu.
OBRAZ_PRZEGLADARKI="mcr.microsoft.com/playwright:v1.65.0-noble@sha256:6e3fb709361521eb27161606e6da6d2674e5e89fa16516cb37d6fdd91372273d"
PRZEGLADARKA="/ms-playwright/chromium_headless_shell-1254/chrome-headless-shell-linux64/chrome-headless-shell"
PROBA_PRZEGLADARKI='<!doctype html><body><script>document.body.textContent=new URLSearchParams(location.search).get("state")</script>'

# Obraz projektu: kontener, w którym biegnie kod aplikacji i laboratorium bez loginów i kluczy konta factory; ten sam
# co IMAGE w scripts/kontener.py laboratorium. Konto factory buduje go z obrazu przeglądarki z gitleaks i mise
# w wersjach i sumach wyżej oraz z python3-pip (dockerfile_projektu). Nowy tag przy każdej zmianie Dockerfile.
OBRAZ_PROJEKTU="factory-projekt:v1.65.0-1"

# Pliki pobierane z repozytorium instalatora w wersji WERSJA. Adres wskazuje tag pełną nazwą refs/tags/,
# żeby gałąź o tej samej nazwie go nie przesłoniła; pliki tagu chroni niezmienne wydanie.
# Nieudane pobranie kończy instalator kodem 1, zanim cokolwiek się zmieni.
PLIKI=(
  "sudoers-maestro"
  "start-factory.sh"
  "skrzynka.py"
  "start-maestro.sh"
  "maestro.service"
  "maestro-retencja.service"
  "maestro-retencja.timer"
  "maestro/CLAUDE.md"
  "maestro/CLAUDE-autor.md"
  "maestro/narzedzia/wyslij.sh"
  "maestro/narzedzia/porzadki-notatek.sh"
  "maestro/narzedzia/pokazanie-szkicu.py"
  "maestro/narzedzia/upowaznienie.py"
  "maestro/narzedzia/dziennik-decyzji.py"
  "maestro/skills/analiza-w-poprzek/SKILL.md"
  "maestro/skills/przeglad-po-projekcie/SKILL.md"
  "maestro/skills/porzadki-notatek/SKILL.md"
  "maestro/skills/opis-zmiany/SKILL.md"
)

# Pliki serwera w jednym drzewie roota (wzor_serwera, drzewo_roota): skrypty startowe, wykonawca rozmowy, umowa Maestro
# w $LIB/maestro/CLAUDE.md i narzędzia Maestro w $LIB/maestro/narzedzia; konta factory i maestro ich nie zmienią.
LIB=/usr/local/lib/factory-serwer
# Foldery wiadomości Maestro: skrzynkę pisze tylko maestro, wyniki tylko factory.
# W przekazaniu maestro kładzie plik z wynikiem pracy w panelu usługi, a factory go czyta i usuwa.
SERWER=/var/lib/factory-serwer
SKRZYNKA="$SERWER/skrzynka"
WYNIKI="$SERWER/wyniki"
PRZEKAZANIE="$SERWER/przekazanie"
JEDNOSTKI=/etc/systemd/system
SUDOERS_CEL=/etc/sudoers.d/maestro
APPARMOR_ROOTLESSKIT=/etc/apparmor.d/usr.bin.rootlesskit
UFW_KATALOG=/etc/ufw
LOG=/var/log/factory-instalator.log

# Nazwa konta Maestro w wydaniach do v1.0.19: instalator przy nim staje (konto_pod_stara_nazwa).
STARE_KONTO="obserwator"
# Nazwa konta Factory w wydaniach do v1.0.20: instalator przy nim staje (konto_pod_stara_nazwa).
STARE_KONTO_FACTORY="fabryka"
OBS_HOME=/home/maestro
FAB_HOME=/home/factory
OBS_DIR=/home/maestro/maestro
LAB_DIR=/home/factory/fabryka
NOTATKI="$OBS_DIR/notatki"
ARCHIWUM="$OBS_DIR/archiwum"
# Archiwum notatek (umowa, „Pamięć”): poza retencją, która czyści tylko $ARCHIWUM.
ARCHIWUM_NOTATEK="$OBS_DIR/archiwum-notatek"
OBS_SETTINGS="$OBS_HOME/.claude/settings.json"
OBS_SKILLE="$OBS_HOME/.claude/skills"
# Osobiste skille Claude Code konta maestro w trybie autora: wzór każdego to maestro/skills/<nazwa>/SKILL.md
# z PLIKI. W trybie użytkownika skille porzadki-notatek i opis-zmiany są w $ZARZADZANE, a skilli autora (SKILLE_AUTORA)
# nie ma.
SKILLE_MAESTRO=(analiza-w-poprzek przeglad-po-projekcie porzadki-notatek opis-zmiany)
SKILLE_AUTORA=(analiza-w-poprzek przeglad-po-projekcie)
OBS_STAN="$OBS_HOME/.claude.json"
OBS_CLAUDE="$OBS_HOME/.local/bin/claude"
FAB_CLAUDE="$FAB_HOME/.local/bin/claude"
FAB_SKILLE="$FAB_HOME/.claude/skills"
# Zapis nazw skilli, które instalator skopiował do FAB_SKILLE (jedna w linii); stan Factory konta factory.
FAB_SKILLE_ZAPIS="$FAB_HOME/.local/state/factory/skille-instalatora"
FAB_SETTINGS="$FAB_HOME/.claude/settings.json"

# Tryb instalacji (autor albo uzytkownik) w pliku roota: zapisuje go tylko opcja --tryb-autora albo pierwsze
# uruchomienie bez niej (uzytkownik).
TRYB_PLIK="$SERWER/tryb"
# Tryb użytkownika: zestaw Factory w folderze roota i skille Factory w folderze zarządzanym Claude Code (czytają go
# wszystkie konta, zmienia tylko root). Wzór każdego drzewa roota to lista sum w WZORY, a zmienione pliki trafiają do
# KOPIE (root, 0700).
ZESTAW=/usr/local/lib/factory
ZARZADZANE=/etc/claude-code/.claude/skills
WZORY="$SERWER/wzory"
KOPIE="$SERWER/kopie"

ZNACZNIK_PATH="# factory-serwer: ścieżka i umask konta (dopisane przez instalator)"
ZNACZNIK_DOCKER="# factory-serwer: Docker bez roota (dopisane przez instalator)"
# Przedrostek znaczników w ~/.profile i ~/.bashrc z wydań do v1.0.20: dopisz_blok zastępuje go nowym, bez drugiego bloku.
STARY_ZNACZNIK_POWLOKI="# fabryka-serwer:"

# --- komunikaty ------------------------------------------------------------------------------------------

LOG_GOTOWY=0

# Komunikat instalatora: na ekran i, od chwili założenia dziennika, do dziennika (root, 0600).
napisz() {
  if [ "$LOG_GOTOWY" -eq 1 ]; then
    printf '%s\n' "$*" | tee -a "$LOG"
  else
    printf '%s\n' "$*"
  fi
}

etap() {
  napisz ""
  napisz "[$1/10] $2"
}

gotowe() {
  napisz "  [x] $*"
}

przerwij() {
  napisz "BŁĄD: $*" >&2
  exit 1
}

# --- opcje, tryb i archiwum zestawu (przed każdą zmianą) -----------------------------------------------------

# czytaj_opcje <argumenty instalatora>: OPCJA_AUTORA (1 z --tryb-autora, inaczej 0) i ZESTAW_PLIK (ścieżka z --zestaw,
# względna liczona od folderu, z którego uruchomiono instalator). Nieznana opcja, --zestaw bez pliku albo archiwum pod
# /home (także po rozwinięciu dowiązań) przerywa instalator kodem 1.
czytaj_opcje() {
  OPCJA_AUTORA=0
  ZESTAW_PLIK=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --tryb-autora) OPCJA_AUTORA=1 ;;
      --zestaw)
        if [ "$#" -lt 2 ] || [ -z "$2" ]; then
          przerwij "Opcja --zestaw wymaga pliku archiwum zestawu Factory. Niczego nie zmieniono."
        fi
        case "$2" in
          /*) ZESTAW_PLIK="$2" ;;
          *) ZESTAW_PLIK="$PWD/$2" ;;
        esac
        # Root nie otwiera ścieżek pod /home: archiwum spod /home, także po rozwinięciu dowiązań, przerywa instalator.
        for sciezka in "$ZESTAW_PLIK" "$(realpath -m -- "$ZESTAW_PLIK" 2> /dev/null || true)"; do
          case "$sciezka" in
            /home|/home/*)
              przerwij "Archiwum zestawu $ZESTAW_PLIK leży pod /home, a root nie otwiera ścieżek pod /home. Skopiuj je do /root (np. /root/zestaw-factory.tar.gz) i podaj tę ścieżkę. Niczego nie zmieniono."
              ;;
          esac
        done
        shift
        ;;
      *) przerwij "Nieznana opcja: $1. Instalator zna tylko --tryb-autora i --zestaw <plik>. Niczego nie zmieniono." ;;
    esac
    shift
  done
}

# ustal_tryb: TRYB to autor z opcją --tryb-autora, inaczej treść pliku $TRYB_PLIK (autor albo uzytkownik), a bez pliku
# uzytkownik. Plik trybu, który jest dowiązaniem, nie jest zwykłym plikiem albo ma inną treść, przerywa instalator.
ustal_tryb() {
  if [ "$OPCJA_AUTORA" = 1 ]; then
    TRYB=autor
    return 0
  fi
  if [ ! -e "$TRYB_PLIK" ] && [ ! -L "$TRYB_PLIK" ]; then
    TRYB=uzytkownik
    return 0
  fi
  if [ -L "$TRYB_PLIK" ] || [ ! -f "$TRYB_PLIK" ]; then
    przerwij "Plik trybu $TRYB_PLIK nie jest zwykłym plikiem. Niczego nie zmieniono."
  fi
  TRYB=$(cat -- "$TRYB_PLIK")
  case "$TRYB" in
    autor | uzytkownik) ;;
    *) przerwij "Plik trybu $TRYB_PLIK ma treść inną niż autor albo uzytkownik. Niczego nie zmieniono." ;;
  esac
}

# zapisz_tryb: TRYB do pliku roota $TRYB_PLIK (root:root 0644).
zapisz_tryb() {
  printf '%s\n' "$TRYB" > "$TMP/tryb"
  zainstaluj_plik "$TMP/tryb" "$TRYB_PLIK" 0644 || true
}

# sprawdz_archiwum <archiwum> <nowy folder>: rozpakowuje archiwum zestawu Factory do folderu, gdy archiwum jest zwykłym
# plikiem, jego lista (tar -tvzf, czytana przed rozpakowaniem) ma tylko zwykłe pliki i foldery, bez członu ".." i bez
# ścieżki od /, a po rozpakowaniu pliki folderu poza SUMY i WERSJA to dokładnie pliki z listy SUMY z tymi samymi
# sumami i plik WERSJA jest. Inaczej kod 1 z powodem na wyjściu błędów.
sprawdz_archiwum() {
  local archiwum="$1" folder="$2" typy nazwy linia pliki
  if [ -L "$archiwum" ] || [ ! -f "$archiwum" ]; then
    echo "Archiwum zestawu $archiwum nie jest zwykłym plikiem." >&2
    return 1
  fi
  if ! typy=$(LC_ALL=C tar --quoting-style=escape -tvzf "$archiwum" 2> /dev/null | cut -c 1) \
    || ! nazwy=$(LC_ALL=C tar --quoting-style=escape -tzf "$archiwum" 2> /dev/null); then
    echo "Nie mogę odczytać listy archiwum zestawu $archiwum." >&2
    return 1
  fi
  if [ -z "$nazwy" ] || [ "$(wc -l <<< "$typy")" != "$(wc -l <<< "$nazwy")" ]; then
    echo "Archiwum zestawu $archiwum jest puste albo ma nieczytelną listę." >&2
    return 1
  fi
  while IFS= read -r linia; do
    case "$linia" in
      - | d) ;;
      *)
        echo "Archiwum zestawu $archiwum ma pozycję, która nie jest zwykłym plikiem ani folderem." >&2
        return 1
        ;;
    esac
  done <<< "$typy"
  while IFS= read -r linia; do
    case "$linia" in
      /*)
        echo "Archiwum zestawu $archiwum ma ścieżkę od /: $linia" >&2
        return 1
        ;;
    esac
    case "/$linia/" in
      */../*)
        echo "Archiwum zestawu $archiwum ma ścieżkę z członem ..: $linia" >&2
        return 1
        ;;
    esac
  done <<< "$nazwy"
  mkdir -- "$folder" || return 1
  if ! tar -xzf "$archiwum" -C "$folder" --no-same-owner 2> /dev/null; then
    echo "Nie mogę rozpakować archiwum zestawu $archiwum." >&2
    return 1
  fi
  if [ -n "$(find "$folder" ! -type f ! -type d -print -quit)" ]; then
    echo "Archiwum zestawu $archiwum ma pozycję, która nie jest zwykłym plikiem ani folderem." >&2
    return 1
  fi
  if [ ! -f "$folder/WERSJA" ] || [ ! -s "$folder/SUMY" ]; then
    echo "Archiwum zestawu $archiwum nie ma pliku WERSJA albo listy SUMY." >&2
    return 1
  fi
  if grep -qvE '^[0-9a-f]{64}  [^/].*$' "$folder/SUMY"; then
    echo "Lista SUMY archiwum zestawu $archiwum ma linię spoza postaci <sha256>  <ścieżka>." >&2
    return 1
  fi
  pliki=$(find "$folder" -type f ! -path "$folder/SUMY" ! -path "$folder/WERSJA" -printf '%P\n' | LC_ALL=C sort) || return 1
  if [ "$pliki" != "$(cut -c 67- "$folder/SUMY" | LC_ALL=C sort)" ]; then
    echo "Pliki archiwum zestawu $archiwum różnią się od listy SUMY (plik spoza listy albo brak pliku z listy)." >&2
    return 1
  fi
  if ! (cd "$folder" && sha256sum -c --quiet --strict SUMY > /dev/null 2>&1); then
    echo "Suma pliku archiwum zestawu $archiwum nie zgadza się z listą SUMY." >&2
    return 1
  fi
}

# archiwum_z_opcji: gdy podano --zestaw, kopiuje archiwum do $TMP/zestaw-factory.tar.gz i rozpakowuje kopię do
# $TMP/zestaw (sprawdz_archiwum); zły plik albo złe archiwum przerywa instalator kodem 1.
archiwum_z_opcji() {
  [ -n "$ZESTAW_PLIK" ] || return 0
  if [ -L "$ZESTAW_PLIK" ] || [ ! -f "$ZESTAW_PLIK" ]; then
    przerwij "Archiwum zestawu $ZESTAW_PLIK nie jest zwykłym plikiem. Niczego nie zmieniono."
  fi
  cp -P -- "$ZESTAW_PLIK" "$TMP/zestaw-factory.tar.gz" || przerwij "Nie mogę odczytać archiwum $ZESTAW_PLIK. Niczego nie zmieniono."
  if [ -L "$TMP/zestaw-factory.tar.gz" ]; then
    przerwij "Archiwum zestawu $ZESTAW_PLIK nie jest zwykłym plikiem. Niczego nie zmieniono."
  fi
  sprawdz_archiwum "$TMP/zestaw-factory.tar.gz" "$TMP/zestaw" \
    || przerwij "Archiwum zestawu $ZESTAW_PLIK nie przechodzi sprawdzenia. Niczego nie zmieniono."
}

# archiwum_z_wydania: tryb użytkownika bez --zestaw. Pobiera zestaw-factory.tar.gz z wydania WERSJA repozytorium REPO
# do $TMP/zestaw-factory.tar.gz, sprawdza jego sumę z ZESTAW_SUMA i rozpakowuje je do $TMP/zestaw (sprawdz_archiwum).
# Błąd pobrania, inna suma albo złe archiwum przerywa instalator kodem 1, zanim cokolwiek się zmieni. W trybie autora
# i z --zestaw nic nie robi.
archiwum_z_wydania() {
  local archiwum="$TMP/zestaw-factory.tar.gz"
  if [ "$TRYB" = autor ] || [ -n "$ZESTAW_PLIK" ]; then
    return 0
  fi
  if ! curl -fsSL "https://github.com/${REPO}/releases/download/${WERSJA}/zestaw-factory.tar.gz" -o "$archiwum"; then
    przerwij "Nie mogę pobrać archiwum zestawu Factory z wydania $WERSJA. Niczego nie zmieniono; sprawdź sieć i uruchom ponownie."
  fi
  if ! echo "$ZESTAW_SUMA  $archiwum" | sha256sum -c - > /dev/null 2>&1; then
    przerwij "Suma SHA-256 archiwum zestawu Factory z wydania $WERSJA nie zgadza się z sumą w instalatorze. Niczego nie zmieniono."
  fi
  sprawdz_archiwum "$archiwum" "$TMP/zestaw" \
    || przerwij "Archiwum zestawu Factory z wydania $WERSJA nie przechodzi sprawdzenia. Niczego nie zmieniono."
  napisz "Archiwum zestawu Factory z wydania $WERSJA pobrane (suma SHA-256 zgodna)."
}

# konto_pod_stara_nazwa: serwer z kontem STARE_KONTO i bez konta maestro ma Maestro z wydania do v1.0.19, a serwer
# z kontem STARE_KONTO_FACTORY i bez konta factory ma Factory z wydania do v1.0.20 (najpierw para Maestro, bo serwer
# sprzed v1.0.20 dostaje najpierw blok wydania v1.0.20). Instalator nie zakłada wtedy drugiego konta i nie przenosi
# starego: kończy się kodem 1, zanim cokolwiek zmieni (przed folderem tymczasowym, dziennikiem, apt-get i useradd).
# Przeniesienie robi blok z instrukcji wydania.
konto_pod_stara_nazwa() {
  if id -u "$STARE_KONTO" > /dev/null 2>&1 && ! id -u maestro > /dev/null 2>&1; then
    przerwij "Ten serwer ma Maestro pod starą nazwą $STARE_KONTO: wklej najpierw blok przeniesienia z instrukcji wydania albo zainstaluj na czystym serwerze."
  fi
  if id -u "$STARE_KONTO_FACTORY" > /dev/null 2>&1 && ! id -u factory > /dev/null 2>&1; then
    przerwij "Ten serwer ma Factory pod starą nazwą konta $STARE_KONTO_FACTORY: wklej najpierw blok przeniesienia z instrukcji wydania albo zainstaluj na czystym serwerze."
  fi
}

# --- warunki startu ----------------------------------------------------------------------------------------

if [ "$(id -u)" -ne 0 ]; then
  echo "Instalator wymaga roota. Uruchom go jako root: sudo bash $0" >&2
  exit 1
fi

if [ ! -r /etc/os-release ]; then
  echo "Nie rozpoznaję systemu (brak /etc/os-release). Instalator działa tylko na Ubuntu." >&2
  exit 1
fi
SYSTEM_ID=$(. /etc/os-release && printf '%s' "${ID:-}")
SYSTEM_WERSJA=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
if [ "$SYSTEM_ID" != "ubuntu" ]; then
  echo "Ten system to nie Ubuntu ($SYSTEM_ID). Instalator działa tylko na Ubuntu." >&2
  exit 1
fi
case "$SYSTEM_WERSJA" in
  24.04 | 26.04) ;;
  *) echo "Uwaga: Ubuntu $SYSTEM_WERSJA nie jest sprawdzone (sprawdzone: 24.04 i 26.04). Instalator idzie dalej." ;;
esac

konto_pod_stara_nazwa
czytaj_opcje "$@"
cd /
umask 022
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
POBRANE="$TMP/pliki"
# Czas tego uruchomienia w nazwach kopii.
CZAS=$(date +%Y%m%d-%H%M%S)
ustal_tryb
archiwum_z_opcji
archiwum_z_wydania
if [ "$TRYB" = autor ]; then
  FOLDER_FACTORY="$LAB_DIR"
  FOLDER_INNEGO_TRYBU="$ZESTAW"
else
  FOLDER_FACTORY="$ZESTAW"
  FOLDER_INNEGO_TRYBU="$LAB_DIR"
fi
# Hak startu sesji konta factory z folderu Factory trybu; polecenie z folderu drugiego trybu znika z ustawień.
HAK_FACTORY="python3 -I -B $FOLDER_FACTORY/scripts/hook_start_sesji.py"
HAK_INNEGO_TRYBU="python3 -I -B $FOLDER_INNEGO_TRYBU/scripts/hook_start_sesji.py"
if [ "$TRYB" = autor ]; then
  OPIS_TRYBU="tryb autora: laboratorium Factory w $LAB_DIR zostaje klonem"
else
  OPIS_TRYBU="tryb użytkownika: pliki Factory w folderach roota tylko do odczytu"
fi
echo "Instalacja w trybie $TRYB ($OPIS_TRYBU)."

# --- pobranie plików instalatora z tagu (przed każdą zmianą) ------------------------------------------------

echo "Pobieram pliki instalatora w wersji $WERSJA."
for plik in "${PLIKI[@]}"; do
  mkdir -p "$POBRANE/$(dirname "$plik")"
  if ! curl -fsSL "https://raw.githubusercontent.com/${REPO}/refs/tags/${WERSJA}/${plik}" -o "$POBRANE/$plik"; then
    przerwij "Nie mogę pobrać pliku $plik w wersji $WERSJA. Niczego nie zmieniono; sprawdź sieć i uruchom ponownie."
  fi
done

touch "$LOG"
chmod 0600 "$LOG"
LOG_GOTOWY=1
napisz "=== Instalator Factory $WERSJA, $(date -Is) ==="
napisz "Tryb instalacji: $TRYB ($OPIS_TRYBU)."
gotowe "pliki instalatora w wersji $WERSJA pobrane"

# --- pomocnicze --------------------------------------------------------------------------------------------

# zainstaluj_plik <źródło w folderze roota> <cel w systemie> <tryb>: root:root; kod 0 = treść się zmieniła.
zainstaluj_plik() {
  if [ -f "$2" ] && cmp -s "$1" "$2"; then
    chown root:root "$2" || przerwij "Nie mogę ustawić właściciela $2."
    chmod "$3" "$2" || przerwij "Nie mogę ustawić trybu $2."
    return 1
  fi
  install -m "$3" -o root -g root "$1" "$2" || przerwij "Nie mogę zapisać $2."
  return 0
}

# sumy_drzewa <folder>: jedna linia "<suma SHA-256>  <ścieżka>" na każdy plik folderu, posortowana po ścieżce (LC_ALL=C);
# dowiązanie (bez podążania za nim) ma zamiast sumy "dowiazanie", a inny plik niż zwykły "inny".
sumy_drzewa() {
  local sciezka
  find "$1" -mindepth 1 ! -type d -printf '%P\0' | LC_ALL=C sort -z | while IFS= read -r -d '' sciezka; do
    if [ -L "$1/$sciezka" ]; then
      printf 'dowiazanie  %s\n' "$sciezka"
    elif [ -f "$1/$sciezka" ]; then
      printf '%s  %s\n' "$(sha256sum < "$1/$sciezka" | cut -d ' ' -f 1)" "$sciezka"
    else
      printf 'inny  %s\n' "$sciezka"
    fi
  done
}

# wlasciciel_root <folder>: każdy plik i folder w folderze należy do root:root.
wlasciciel_root() {
  [ -z "$(find "$1" \( ! -uid 0 -o ! -gid 0 \) -print -quit)" ]
}

# tryby_jak_wzor <wzór> <cel>: cel ma te same ścieżki co wzór, foldery 0755, pliki 0644, a wykonywalne we wzorze 0755.
tryby_jak_wzor() {
  local oczekiwane
  oczekiwane=$(find "$1" \( -type d -printf '755 %P\n' \) -o \( -type f -perm /111 -printf '755 %P\n' \) \
    -o \( -type f -printf '644 %P\n' \) | LC_ALL=C sort) || return 1
  [ "$oczekiwane" = "$(find "$2" -printf '%m %P\n' | LC_ALL=C sort)" ]
}

# drzewo_roota <wzór w $TMP> <cel poza /home> <nazwa>: kładzie drzewo roota z wzoru i przy każdym uruchomieniu
# przywraca je do wzoru z kopią i wypisem.
# - Bez celu (pierwsze położenie) kładzie wzór, bez wypisu przywróconych plików i bez kopii.
# - Z celem porównuje go z ostatnim wzorem (lista $WZORY/<nazwa>.sumy), a bez listy z nowym wzorem. Każdy zmieniony
#   albo brakujący plik wypisuje linią "przywrócony do wzoru" (bez listy: "różni się od wydania"), a dodatkowy
#   "usunięty plik spoza wzoru"; zmieniony i dodatkowy plik albo dowiązanie kopiuje, bez podążania za dowiązaniem, do
#   $KOPIE/$CZAS/<nazwa>/<ścieżka>, a folder kopii wypisuje jedną linią. Cel, który jest dowiązaniem albo nie jest
#   folderem, przenosi do kopii w całości.
# - Gdy cel różni się od nowego wzoru albo ma innego właściciela niż root:root lub inne tryby (tryby_jak_wzor), kładzie
#   wzór obok celu i podmienia go dwoma mv, a stare drzewo usuwa (jego zmienione pliki są już w kopii). Przed podmianą
#   $ZESTAW albo $ZARZADZANE przerywa instalator, gdy konto factory ma proces autopilota z zestawu albo gdy pgrep
#   nie odpowiada (kod inny niż 0 i 1).
# - Na końcu zapisuje listę sum nowego wzoru. DRZEWO_ZMIENIONE=1, gdy cel się zmienił, inaczej 0.
drzewo_roota() {
  local wzor="$1" cel="$2" nazwa="$3"
  local lista="$WZORY/$3.sumy" kopia="$KOPIE/$CZAS/$3" nowe="$TMP/sumy-$3" stan="$TMP/stan-$3"
  local odniesienie slowo porownanie rodzaj sciezka podmiana=0 obcy=0 skopiowane=0 kod_pgrep
  DRZEWO_ZMIENIONE=0
  if [ -n "$(find "$wzor" ! -type f ! -type d -print -quit)" ]; then
    przerwij "Wzór $cel ma pozycję, która nie jest zwykłym plikiem ani folderem."
  fi
  sumy_drzewa "$wzor" > "$nowe" || przerwij "Nie mogę policzyć sum wzoru $cel."
  folder_systemu "$(dirname "$cel")" root:root 0755
  folder_systemu "$WZORY" root:root 0700
  # Resztki przerwanego uruchomienia obok celu.
  rm -rf --one-file-system -- "$cel".nowy-* "$cel".stary-*
  if [ -L "$cel" ] || { [ -e "$cel" ] && [ ! -d "$cel" ]; }; then
    obcy=1
    podmiana=1
  elif [ -d "$cel" ]; then
    sumy_drzewa "$cel" > "$stan" || przerwij "Nie mogę policzyć sum $cel."
    if ! cmp -s "$stan" "$nowe" || ! wlasciciel_root "$cel" || ! tryby_jak_wzor "$wzor" "$cel"; then
      podmiana=1
    fi
  else
    podmiana=1
  fi
  if [ "$podmiana" = 1 ] && { [ "$cel" = "$ZESTAW" ] || [ "$cel" = "${ZARZADZANE-}" ]; }; then
    kod_pgrep=0
    pgrep -u factory -f "$ZESTAW/scripts/autopilot.py" > /dev/null 2>&1 || kod_pgrep=$?
    case "$kod_pgrep" in
      0) przerwij "Konto factory ma działający przebieg autopilota z $ZESTAW. Poczekaj na koniec przebiegu i uruchom instalator ponownie; $cel się nie zmienił." ;;
      1) ;;
      *) przerwij "Nie mogę sprawdzić, czy konto factory ma działający przebieg autopilota (pgrep, kod $kod_pgrep); $cel się nie zmienił." ;;
    esac
  fi
  if [ "$obcy" = 1 ]; then
    folder_systemu "$KOPIE" root:root 0700
    mkdir -p -- "$KOPIE/$CZAS"
    mv -- "$cel" "$kopia" || przerwij "Nie mogę przenieść $cel do kopii $kopia."
    napisz "  przeniesiony do kopii, bo nie jest folderem: $cel"
    skopiowane=1
  elif [ -d "$cel" ]; then
    if [ -f "$lista" ]; then
      odniesienie="$lista"
      slowo="przywrócony do wzoru"
    else
      odniesienie="$nowe"
      slowo="różni się od wydania"
    fi
    porownanie=$(LC_ALL=C awk '
      { i = index($0, "  "); s = substr($0, 1, i - 1); p = substr($0, i + 2) }
      FILENAME == ARGV[1] { wzor[p] = s; next }
      { jest[p] = 1; if (!(p in wzor)) print "dodatkowy\t" p; else if (wzor[p] != s) print "zmieniony\t" p }
      END { for (p in wzor) if (!(p in jest)) print "brak\t" p }' "$odniesienie" "$stan" | LC_ALL=C sort) \
      || przerwij "Nie mogę porównać $cel ze wzorem."
    while IFS=$'\t' read -r rodzaj sciezka; do
      [ -n "$rodzaj" ] || continue
      if [ "$rodzaj" = dodatkowy ]; then
        napisz "  usunięty plik spoza wzoru: $cel/$sciezka"
      else
        napisz "  $slowo: $cel/$sciezka"
      fi
      # Brakujący plik nie ma wersji do kopii; jego ścieżki root nie otwiera (mogłaby iść przez dowiązanie).
      [ "$rodzaj" != brak ] || continue
      [ "$skopiowane" = 1 ] || folder_systemu "$KOPIE" root:root 0700
      mkdir -p -- "$(dirname -- "$kopia/$sciezka")"
      cp -a -- "$cel/$sciezka" "$kopia/$sciezka" || przerwij "Nie mogę skopiować $cel/$sciezka do kopii $kopia."
      skopiowane=1
    done <<< "$porownanie"
  fi
  if [ "$skopiowane" = 1 ]; then
    napisz "  kopia zmienionych plików: $kopia"
  fi
  if [ "$podmiana" = 1 ]; then
    cp -R -- "$wzor" "$cel.nowy-$CZAS" || przerwij "Nie mogę położyć wzoru obok $cel."
    chown -R -h root:root "$cel.nowy-$CZAS" || przerwij "Nie mogę ustawić właściciela wzoru obok $cel."
    chmod -R u=rwX,go=rX,ug-s "$cel.nowy-$CZAS" || przerwij "Nie mogę ustawić trybów wzoru obok $cel."
    if [ -d "$cel" ]; then
      mv -- "$cel" "$cel.stary-$CZAS" || przerwij "Nie mogę podmienić $cel."
    fi
    mv -- "$cel.nowy-$CZAS" "$cel" || przerwij "Nie mogę podmienić $cel; poprzednie drzewo jest w $cel.stary-$CZAS."
    rm -rf --one-file-system -- "$cel.stary-$CZAS"
    DRZEWO_ZMIENIONE=1
    gotowe "$cel położony ze wzoru"
  else
    gotowe "$cel równy wzorowi"
  fi
  zainstaluj_plik "$nowe" "$lista" 0600 || true
}

# wzor_serwera <folder>: wzór drzewa $LIB z pobranych plików: start-factory.sh, skrzynka.py, start-maestro.sh,
# umowa Maestro maestro/CLAUDE.md (w trybie autora umowa i dodatek autora maestro/CLAUDE-autor.md sklejone w jeden
# plik, z pustą linią między nimi) i narzędzia Maestro maestro/narzedzia/{wyslij.sh,porzadki-notatek.sh,
# pokazanie-szkicu.py,upowaznienie.py,dziennik-decyzji.py} w obu trybach (oba haki są w ustawieniach Maestro w obu
# trybach).
# Skrypty i narzędzia mają tryb 0755, umowa 0644.
wzor_serwera() {
  local wzor="$1" plik
  mkdir -p -- "$wzor/maestro/narzedzia" || przerwij "Nie mogę założyć wzoru plików serwera $wzor."
  for plik in start-factory.sh skrzynka.py start-maestro.sh maestro/narzedzia/wyslij.sh \
    maestro/narzedzia/porzadki-notatek.sh maestro/narzedzia/pokazanie-szkicu.py maestro/narzedzia/dziennik-decyzji.py \
    maestro/narzedzia/upowaznienie.py; do
    cp -- "$POBRANE/$plik" "$wzor/$plik" || przerwij "Nie mogę położyć $plik we wzorze plików serwera."
    chmod 0755 "$wzor/$plik" || przerwij "Nie mogę ustawić trybu $plik we wzorze plików serwera."
  done
  if [ "$TRYB" = autor ]; then
    { cat -- "$POBRANE/maestro/CLAUDE.md" && printf '\n' && cat -- "$POBRANE/maestro/CLAUDE-autor.md"; } \
      > "$wzor/maestro/CLAUDE.md" || przerwij "Nie mogę skleić umowy Maestro z dodatkiem autora."
  else
    cp -- "$POBRANE/maestro/CLAUDE.md" "$wzor/maestro/CLAUDE.md" || przerwij "Nie mogę położyć umowy Maestro we wzorze."
  fi
  chmod 0644 "$wzor/maestro/CLAUDE.md" || przerwij "Nie mogę ustawić trybu umowy Maestro we wzorze."
}

# w_grupie <konto> <grupa>
w_grupie() {
  case " $(id -nG "$1") " in
    *" $2 "*) return 0 ;;
  esac
  return 1
}

# dopisz_blok <konto> <plik konta> <znacznik> <treść>: dopisuje blok raz, z konta właściciela. Linię starego znacznika
# (STARY_ZNACZNIK_POWLOKI z tą samą resztą co <znacznik>) zastępuje w miejscu nowym znacznikiem, a nie dopisuje
# drugiego bloku: treść bloków nie zależy od nazwy konta. Plik czyta i zapisuje konto, zmiana idzie w $TMP.
dopisz_blok() {
  local stary="$STARY_ZNACZNIK_POWLOKI${3#*:}"
  if sudo -u "$1" grep -qF "$3" "$2" 2> /dev/null; then
    return 0
  fi
  if sudo -u "$1" grep -qxF "$stary" "$2" 2> /dev/null; then
    sudo -u "$1" cat -- "$2" > "$TMP/powloka"
    awk -v stary="$stary" -v nowy="$3" '$0 == stary { print nowy; next } { print }' "$TMP/powloka" > "$TMP/powloka.nowa"
    sudo -u "$1" tee -- "$2" < "$TMP/powloka.nowa" > /dev/null
    return 0
  fi
  printf '\n%s\n%s\n' "$3" "$4" | sudo -u "$1" tee -a "$2" > /dev/null
}

# zakres_podrzedny <plik /etc/subuid albo /etc/subgid> <opcja usermod>: co najmniej 65 536 identyfikatorów.
zakres_podrzedny() {
  local start
  if awk -F: '$1 == "factory" && $3 >= 65536 { ok = 1 } END { exit !ok }' "$1"; then
    return 0
  fi
  start=$(awk -F: 'BEGIN { m = 100000 } { e = $2 + $3; if (e > m) m = e } END { print m }' "$1")
  usermod "$2" "$start-$((start + 65535))" factory
}

# porty_ssh: każdy port z `sshd -T`, jeden w linii; kod 1 przy błędzie `sshd -T` albo bez portu. Brakujący /run/sshd
# (ssh.service zakłada go tylko wtedy, gdy działa, a bez niego `sshd -T` kończy się błędem) zakłada jak ssh.service.
porty_ssh() {
  local wynik porty
  if [ ! -d /run/sshd ]; then
    install -d -m 0755 -o root -g root /run/sshd || return 1
  fi
  wynik=$(sshd -T 2> /dev/null) || return 1
  porty=$(printf '%s\n' "$wynik" | awk '$1 == "port" { print $2 }')
  [ -n "$porty" ] || return 1
  printf '%s\n' "$porty"
}

# regula_portu_w_krotkach: krotka reguły wejścia (`### tuple ###`) w user.rules albo user6.rules zapory ma port $1
# w polu portu celu: sam, na liście albo w zakresie, dla tcp albo każdego protokołu. `ufw` rozwija tam port profilu
# (np. OpenSSH), więc to rozpoznaje regułę, której pierwsza kolumna `ufw status` nie podaje jako portu. Kierunek
# jest ostatnim polem krotki przed opcjonalnym `comment=`.
regula_portu_w_krotkach() {
  { cat "$UFW_KATALOG/user.rules" "$UFW_KATALOG/user6.rules" 2> /dev/null || true; } | awk -v p="$1" '
    $1 == "###" && $2 == "tuple" && $3 == "###" {
      kierunek = ($NF ~ /^comment=/) ? $(NF - 1) : $NF
    }
    $1 == "###" && $2 == "tuple" && $3 == "###" && $4 !~ /^route:/ && ($5 == "tcp" || $5 == "any") &&
      kierunek ~ /^in(_|$)/ {
      n = split($6, czesci, ",")
      for (i = 1; i <= n; i++) {
        if (split(czesci[i], zakres, ":") == 2) {
          if (p + 0 >= zakres[1] + 0 && p + 0 <= zakres[2] + 0) jest = 1
        } else if (czesci[i] == p) {
          jest = 1
        }
      }
    }
    END { exit !jest }'
}

# wlacz_zapore: zapora z wejściem otwartym tylko dla SSH. Wyłączona: domyślne zasady, reguła każdego portu SSH
# i włączenie na końcu, po regułach, żeby nie odciąć bieżącej sesji SSH. Włączona: tylko reguła portu SSH, którego
# żadna reguła wejścia nie wymienia, także przez profil, listę albo zakres w krotkach zapory (`ufw allow` zastąpiłby
# regułę tego portu z inną akcją, a obok reguły z adresem otworzyłby port dla wszystkich); bez zmiany zasad, bez usuwania
# reguł i bez ponownego włączenia. Bez portu SSH z `sshd -T` kończy się kodem 1 przed pierwszą zmianą zapory.
wlacz_zapore() {
  local porty port stan dopisane=""
  if ! porty=$(porty_ssh); then
    napisz "  Uwaga: sshd -T nie podał portu SSH, więc zapory nie zmieniam. Sprawdź: sshd -T | grep '^port'; potem uruchom instalator ponownie."
    return 1
  fi
  if ! stan=$(LC_ALL=C ufw status 2> /dev/null); then
    napisz "  Uwaga: ufw status nie działa, więc zapory nie zmieniam. Sprawdź: ufw status; potem uruchom instalator ponownie."
    return 1
  fi
  if printf '%s\n' "$stan" | grep -qx 'Status: active'; then
    for port in $porty; do
      if ! printf '%s\n' "$stan" \
        | awk -v p="$port" '($1 == p || $1 == p "/tcp") && !/[[:space:]]OUT[[:space:]]/ { jest = 1 } END { exit !jest }' \
        && ! regula_portu_w_krotkach "$port"; then
        ufw allow "$port/tcp" > /dev/null || return 1
        dopisane="$dopisane $port"
      fi
    done
    if [ -n "$dopisane" ]; then
      gotowe "zapora już włączona; dopisana reguła SSH dla portu$dopisane (zasady i inne reguły bez zmian)"
    else
      gotowe "zapora już włączona z regułą SSH (zasady i reguły bez zmian)"
    fi
    return 0
  fi
  ufw default deny incoming > /dev/null || return 1
  ufw default allow outgoing > /dev/null || return 1
  for port in $porty; do
    ufw allow "$port/tcp" > /dev/null || return 1
  done
  ufw --force enable > /dev/null || return 1
  gotowe "zapora włączona: wejście tylko dla SSH (port ${porty//$'\n'/, })"
}

# --- 1. pakiety --------------------------------------------------------------------------------------------

etap 1 "Pakiety systemu"
export DEBIAN_FRONTEND=noninteractive
# Na świeżym serwerze unattended-upgrades i cloud-init trzymają blokadę dpkg; apt-get czeka do 10 minut.
APT_CZEKAJ=(-o DPkg::Lock::Timeout=600)
napisz "  Gdy system sam instaluje aktualizacje, apt czeka na nie do 10 minut."
apt-get "${APT_CZEKAJ[@]}" update -q
apt-get "${APT_CZEKAJ[@]}" install -y -q ca-certificates curl git jq tmux uidmap dbus-user-session ufw

ARCH=$(dpkg --print-architecture)
KOD_UBUNTU=$(. /etc/os-release && printf '%s' "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
install -m 0755 -d /etc/apt/keyrings

if [ ! -s /etc/apt/keyrings/githubcli-archive-keyring.gpg ]; then
  curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o "$TMP/githubcli-archive-keyring.gpg"
  install -m 0644 -o root -g root "$TMP/githubcli-archive-keyring.gpg" /etc/apt/keyrings/githubcli-archive-keyring.gpg
fi
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' \
  "$ARCH" > "$TMP/github-cli.list"
zainstaluj_plik "$TMP/github-cli.list" /etc/apt/sources.list.d/github-cli.list 0644 || true

if [ ! -s /etc/apt/keyrings/docker.asc ]; then
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o "$TMP/docker.asc"
  install -m 0644 -o root -g root "$TMP/docker.asc" /etc/apt/keyrings/docker.asc
fi
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu %s stable\n' \
  "$ARCH" "$KOD_UBUNTU" > "$TMP/docker.list"
zainstaluj_plik "$TMP/docker.list" /etc/apt/sources.list.d/docker.list 0644 || true

apt-get "${APT_CZEKAJ[@]}" update -q
apt-get "${APT_CZEKAJ[@]}" install -y -q gh docker-ce docker-ce-cli containerd.io docker-ce-rootless-extras \
  docker-buildx-plugin docker-compose-plugin

# Demon Dockera roota jest wyłączony: factory używa tylko Dockera bez roota.
systemctl disable --now docker.service docker.socket > /dev/null 2>&1 || true
rm -f /var/run/docker.sock
gotowe "pakiety, GitHub CLI i Docker zainstalowane; demon Dockera roota wyłączony"

# gitleaks: archiwum z wydania na GitHubie, suma SHA-256 sprawdzona przed instalacją; tylko amd64 (suma dotyczy linux_x64).
if [ "$ARCH" = "amd64" ]; then
  if /usr/local/bin/gitleaks version 2> /dev/null | grep -qF "$GITLEAKS_WERSJA"; then
    gotowe "gitleaks $GITLEAKS_WERSJA już jest"
  else
    GITLEAKS_ARCHIWUM="$TMP/gitleaks_${GITLEAKS_WERSJA}_linux_x64.tar.gz"
    curl -fsSL "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_WERSJA}/gitleaks_${GITLEAKS_WERSJA}_linux_x64.tar.gz" \
      -o "$GITLEAKS_ARCHIWUM" || przerwij "Nie mogę pobrać gitleaks $GITLEAKS_WERSJA; sprawdź sieć i uruchom ponownie."
    if ! echo "$GITLEAKS_SUMA  $GITLEAKS_ARCHIWUM" | sha256sum -c - > /dev/null 2>&1; then
      przerwij "Suma SHA-256 pobranego gitleaks $GITLEAKS_WERSJA nie zgadza się z sumą w instalatorze. Niczego nie zainstalowano."
    fi
    mkdir -p "$TMP/gitleaks"
    tar -xzf "$GITLEAKS_ARCHIWUM" -C "$TMP/gitleaks" gitleaks || przerwij "Nie mogę rozpakować gitleaks $GITLEAKS_WERSJA."
    install -m 0755 -o root -g root "$TMP/gitleaks/gitleaks" /usr/local/bin/gitleaks \
      || przerwij "Nie mogę zapisać /usr/local/bin/gitleaks."
    gotowe "gitleaks $GITLEAKS_WERSJA zainstalowany (suma SHA-256 zgodna)"
  fi
else
  napisz "  Uwaga: gitleaks $GITLEAKS_WERSJA instaluję tylko na amd64, a ten serwer to $ARCH. Pomijam gitleaks."
fi

# mise: binarka z wydania na GitHubie, suma SHA-256 sprawdzona przed instalacją; tylko amd64 (suma dotyczy linux-x64).
# Instalator niczego nie odinstalowuje i nie wybiera żadnego języka: dane mise konto factory zakłada samo
# przy pierwszym użyciu, a wersję języka zapisuje krok Factory w folderze projektu.
if [ "$ARCH" = "amd64" ]; then
  if /usr/local/bin/mise --version 2> /dev/null | grep -qF "$MISE_WERSJA"; then
    gotowe "mise $MISE_WERSJA już jest"
  else
    MISE_PLIK="$TMP/mise-v${MISE_WERSJA}-linux-x64"
    curl -fsSL "https://github.com/jdx/mise/releases/download/v${MISE_WERSJA}/mise-v${MISE_WERSJA}-linux-x64" \
      -o "$MISE_PLIK" || przerwij "Nie mogę pobrać mise $MISE_WERSJA; sprawdź sieć i uruchom ponownie."
    if ! echo "$MISE_SUMA  $MISE_PLIK" | sha256sum -c - > /dev/null 2>&1; then
      przerwij "Suma SHA-256 pobranego mise $MISE_WERSJA nie zgadza się z sumą w instalatorze. Niczego nie zainstalowano."
    fi
    install -m 0755 -o root -g root "$MISE_PLIK" /usr/local/bin/mise \
      || przerwij "Nie mogę zapisać /usr/local/bin/mise."
    gotowe "mise $MISE_WERSJA zainstalowany (suma SHA-256 zgodna)"
  fi
else
  napisz "  Uwaga: mise $MISE_WERSJA instaluję tylko na amd64, a ten serwer to $ARCH. Pomijam mise."
fi

# Zapora: błąd nie przerywa instalatora (reszta nie zależy od zapory), a lista sprawdzeń pokaże ją jako „nie działa”.
wlacz_zapore || napisz "  Zapory nie zmieniono; lista sprawdzeń pokaże ją jako „nie działa”."

# --- 2. konta, grupy i reguła sudo -------------------------------------------------------------------------

etap 2 "Konta maestro i factory"
for konto in factory maestro; do
  if id -u "$konto" > /dev/null 2>&1; then
    gotowe "konto $konto już jest"
  else
    useradd -m -s /bin/bash "$konto"
    gotowe "konto $konto założone"
  fi
done

# Factory nie widzi Maestro; Maestro czyta pliki Factory przez grupę factory.
chmod 0700 "$OBS_HOME"
chmod 0750 "$FAB_HOME"
if ! w_grupie maestro factory; then
  usermod -aG factory maestro
fi
for grupa in sudo docker; do
  if w_grupie factory "$grupa"; then
    gpasswd -d factory "$grupa" > /dev/null
    napisz "  usunięto konto factory z grupy $grupa"
  fi
done
zakres_podrzedny /etc/subuid --add-subuids
zakres_podrzedny /etc/subgid --add-subgids
# umask 022 kont factory i maestro w jednym miejscu: pam_umask czyta "umask=" z pola GECOS przed
# ustawieniami z /etc/login.defs (USERGROUPS_ENAB daje 002), więc każda sesja PAM konta (sudo -u, menedżer
# użytkownika, logowanie) tworzy pliki bez zapisu dla grupy. Factory nie daje zapisu grupie factory,
# w której jest maestro; maestro nie daje grupie factory zapisu w skrzynce.
for konto in factory maestro; do
  case "$(getent passwd "$konto" | cut -d: -f5)" in
    *umask=022*) ;;
    *) chfn -o umask=022 "$konto" ;;
  esac
done
gotowe "tryby katalogów domowych, grupy, umask kont factory i maestro i zakresy podrzędnych identyfikatorów ustawione"

if ! visudo -c -f "$POBRANE/sudoers-maestro" > /dev/null; then
  przerwij "Reguła sudo Maestro nie przechodzi visudo -c -f."
fi
zainstaluj_plik "$POBRANE/sudoers-maestro" "$SUDOERS_CEL" 0440 || true
if ! visudo -c > /dev/null; then
  przerwij "Konfiguracja sudo nie przechodzi visudo -c po dodaniu reguły Maestro."
fi
gotowe "reguła sudo Maestro zainstalowana"

# folder_systemu <folder> <właściciel:grupa> <tryb>: folder systemu zakłada i poprawia root.
folder_systemu() {
  install -d -m "$3" -o "${2%%:*}" -g "${2##*:}" "$1" || przerwij "Nie mogę założyć folderu $1."
  chown "$2" "$1" || przerwij "Nie mogę ustawić właściciela $1."
  chmod "$3" "$1" || przerwij "Nie mogę ustawić trybu $1."
}
# Skrzynkę pisze tylko maestro, a factory czyta przez grupę (setgid: nowe pliki dostają grupę factory).
# Wyniki pisze tylko factory, a maestro czyta przez grupę factory.
folder_systemu "$SERWER" root:root 0755
folder_systemu "$SKRZYNKA" maestro:factory 2750
folder_systemu "$WYNIKI" factory:factory 0750
# Przekazanie: maestro kładzie plik, factory czyta go i usuwa (grupa factory z zapisem, setgid, bez bitu sticky).
folder_systemu "$PRZEKAZANIE" maestro:factory 2770
gotowe "foldery $SKRZYNKA, $WYNIKI i $PRZEKAZANIE założone"
# Folder z v1.0.4, którego od v1.0.5 nie ma: zgody zapisuje autopilot jak na Macu.
rm -rf --one-file-system -- "$SERWER/zaufane" || przerwij "Nie mogę usunąć folderu $SERWER/zaufane z v1.0.4."
gotowe "folderu $SERWER/zaufane nie ma"
zapisz_tryb
gotowe "tryb $TRYB zapisany w $TRYB_PLIK"
# Pliki serwera, umowa i narzędzia Maestro w drzewie roota $LIB: każde uruchomienie przywraca je do wzoru z kopią
# i wypisem. Zmiana drzewa restartuje sesję Maestro w etapie 7, bo umowę sesja dostaje przy starcie.
WZOR_SERWERA="$TMP/serwer"
wzor_serwera "$WZOR_SERWERA"
drzewo_roota "$WZOR_SERWERA" "$LIB" serwer
ZMIANA_SERWERA=$DRZEWO_ZMIENIONE

# --- 3. Claude Code --------------------------------------------------------------------------------------

etap 3 "Claude Code na obu kontach"
for konto in maestro factory; do
  if sudo -u "$konto" test -x "/home/$konto/.local/bin/claude"; then
    gotowe "Claude Code na koncie $konto już jest"
  else
    napisz "  instaluję Claude Code na koncie $konto"
    curl -fsSL https://claude.ai/install.sh | sudo -u "$konto" bash
  fi
done

BLOK_MAESTRO='export PATH="$HOME/.local/bin:$PATH"'
BLOK_FACTORY='export PATH="$HOME/.local/bin:$PATH"
umask 022'
for plik in .profile .bashrc; do
  dopisz_blok maestro "$OBS_HOME/$plik" "$ZNACZNIK_PATH" "$BLOK_MAESTRO"
  dopisz_blok factory "$FAB_HOME/$plik" "$ZNACZNIK_PATH" "$BLOK_FACTORY"
done
gotowe "ścieżka do Claude Code w .profile i .bashrc obu kont"

# --- 4. Docker bez roota ---------------------------------------------------------------------------------

etap 4 "Docker bez roota na koncie factory"
FAB_UID=$(id -u factory)
FAB_RUN="/run/user/$FAB_UID"

# Polecenie konta factory z jej sesją systemd (sudo nie daje XDG_RUNTIME_DIR ani D-Bus).
jako_factory_z_sesja() {
  sudo -u factory env "XDG_RUNTIME_DIR=$FAB_RUN" "DBUS_SESSION_BUS_ADDRESS=unix:path=$FAB_RUN/bus" "$@"
}

# Polecenie docker konta factory (Docker bez roota) z jej sesją.
docker_factory() {
  jako_factory_z_sesja env "DOCKER_HOST=unix://$FAB_RUN/docker.sock" docker "$@"
}

# Ubuntu 24.04+ ogranicza przestrzenie nazw bez profilu AppArmor; profil tylko dla rootlesskit,
# bez wyłączania ograniczenia w całym systemie.
if [ "$(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2> /dev/null || echo 0)" = "1" ]; then
  if grep -rqsF "/usr/bin/rootlesskit" /etc/apparmor.d; then
    gotowe "profil AppArmor dla rootlesskit już jest"
  else
    cat > "$TMP/usr.bin.rootlesskit" << 'PROFIL'
abi <abi/4.0>,
include <tunables/global>

"/usr/bin/rootlesskit" flags=(unconfined) {
  userns,

  include if exists <local/usr.bin.rootlesskit>
}
PROFIL
    zainstaluj_plik "$TMP/usr.bin.rootlesskit" "$APPARMOR_ROOTLESSKIT" 0644 || true
    apparmor_parser -r "$APPARMOR_ROOTLESSKIT"
    gotowe "profil AppArmor dla rootlesskit dodany"
  fi
fi

loginctl enable-linger factory
systemctl start "user@$FAB_UID.service"
for _ in $(seq 1 30); do
  if [ -S "$FAB_RUN/bus" ]; then
    break
  fi
  sleep 1
done
if [ ! -S "$FAB_RUN/bus" ]; then
  przerwij "Sesja systemd konta factory nie wystartowała ($FAB_RUN/bus). Uruchom instalator ponownie."
fi

if jako_factory_z_sesja systemctl --user is-active --quiet docker.service; then
  gotowe "Docker bez roota już działa"
else
  jako_factory_z_sesja /usr/bin/dockerd-rootless-setuptool.sh install
  jako_factory_z_sesja systemctl --user enable --now docker.service
  gotowe "Docker bez roota uruchomiony"
fi
BLOK_DOCKERA="export DOCKER_HOST=unix://$FAB_RUN/docker.sock"
for plik in .profile .bashrc; do
  dopisz_blok factory "$FAB_HOME/$plik" "$ZNACZNIK_DOCKER" "$BLOK_DOCKERA"
done

# Przeglądarka do testów aplikacji: obraz pobiera konto factory raz; kolejne uruchomienie go nie pobiera.
if docker_factory image inspect "$OBRAZ_PRZEGLADARKI" > /dev/null 2>&1; then
  gotowe "obraz przeglądarki do testów aplikacji już jest"
else
  napisz "  Pobieram obraz przeglądarki do testów aplikacji: ok. 1 GB pobierania, 3,6 GB na dysku."
  docker_factory pull "$OBRAZ_PRZEGLADARKI" \
    || przerwij "Nie mogę pobrać obrazu przeglądarki $OBRAZ_PRZEGLADARKI. Sprawdź sieć i wolne miejsce na dysku (df -h), potem uruchom instalator ponownie."
  gotowe "obraz przeglądarki do testów aplikacji pobrany"
fi

# Dockerfile obrazu projektu na standardowe wyjście: obraz przeglądarki, python3-pip, gitleaks i mise z sumami
# SHA-256 instalatora, a na końcu sprawdzenie, że obraz ma programy z required-programs.json zabezpieczeń.
dockerfile_projektu() {
  cat << DOCKERFILE
FROM $OBRAZ_PRZEGLADARKI
RUN apt-get update && apt-get install -y --no-install-recommends python3-pip && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/gitleaks.tar.gz https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_WERSJA}/gitleaks_${GITLEAKS_WERSJA}_linux_x64.tar.gz \\
  && echo "$GITLEAKS_SUMA  /tmp/gitleaks.tar.gz" | sha256sum -c - \\
  && tar -xzf /tmp/gitleaks.tar.gz --no-same-owner -C /usr/local/bin gitleaks \\
  && chmod 0755 /usr/local/bin/gitleaks && rm -f /tmp/gitleaks.tar.gz
RUN curl -fsSL -o /usr/local/bin/mise https://github.com/jdx/mise/releases/download/v${MISE_WERSJA}/mise-v${MISE_WERSJA}-linux-x64 \\
  && echo "$MISE_SUMA  /usr/local/bin/mise" | sha256sum -c - \\
  && chmod 0755 /usr/local/bin/mise
RUN command -v git && command -v python3 && command -v gitleaks && command -v mise && command -v pip3
DOCKERFILE
}

# Obraz projektu: konto factory buduje go raz z Dockerfile podanego przez standardowe wejście, bez kontekstu budowy.
if docker_factory image inspect "$OBRAZ_PROJEKTU" > /dev/null 2>&1; then
  gotowe "obraz projektu już jest"
else
  napisz "  Buduję obraz projektu, w którym biegnie kod aplikacji bez loginów i kluczy: ok. 150 MB pobierania."
  dockerfile_projektu | docker_factory build -t "$OBRAZ_PROJEKTU" - \
    || przerwij "Nie mogę zbudować obrazu projektu $OBRAZ_PROJEKTU. Sprawdź sieć i wolne miejsce na dysku (df -h), potem uruchom instalator ponownie."
  gotowe "obraz projektu zbudowany"
fi

# --- 5. logowania ------------------------------------------------------------------------------------------

etap 5 "Logowania"
napisz "  Każde logowanie pokaże adres do otwarcia w przeglądarce. Po zalogowaniu strona"
napisz "  pokaże kod; wklej go tutaj i naciśnij Enter. Kody nie trafiają do dziennika."

# zaloguj_claude <konto> <plik claude> <opis>
zaloguj_claude() {
  if sudo -u "$1" "$2" auth status > /dev/null 2>&1; then
    gotowe "$3 jest zalogowany"
    return 0
  fi
  napisz "  Zaloguj $3 (konto Claude z subskrypcją i Remote Control)."
  sudo -u "$1" "$2" auth login || true
  if ! sudo -u "$1" "$2" auth status > /dev/null 2>&1; then
    przerwij "Logowanie: $3 nie jest zalogowany. Uruchom instalator ponownie; zrobione kroki zostaną pominięte."
  fi
  gotowe "$3 zalogowany"
}

zaloguj_claude maestro "$OBS_CLAUDE" "Claude Maestro"
zaloguj_claude factory "$FAB_CLAUDE" "Claude Factory"

if sudo -u factory gh auth status > /dev/null 2>&1; then
  gotowe "GitHub Factory jest zalogowany"
else
  napisz "  Zaloguj GitHub Factory: otwórz github.com/login/device i wpisz kod, który pokaże się niżej."
  sudo -u factory gh auth login --web --git-protocol https --hostname github.com || true
  if ! sudo -u factory gh auth status > /dev/null 2>&1; then
    przerwij "Logowanie: GitHub Factory nie jest zalogowany. Uruchom instalator ponownie."
  fi
  gotowe "GitHub Factory zalogowany"
fi
sudo -u factory gh auth setup-git

# --- 6. folder Maestro i ustawienia --------------------------------------------------------------------

etap 6 "Folder Maestro, umowa i ustawienia"
sudo -u maestro mkdir -p "$OBS_DIR" "$NOTATKI" "$ARCHIWUM" "$ARCHIWUM_NOTATEK" "$OBS_HOME/.claude"
# Klucze usług od człowieka (umowa Maestro, „Panele usług”): folder tylko konta maestro.
sudo -u maestro mkdir -p "$OBS_DIR/klucze"
sudo -u maestro chmod 0700 "$OBS_DIR/klucze"

# przejscie_plikow_maestro: dawne pliki Maestro w folderze konta (do v1.0.17): umowa CLAUDE.md i narzędzia
# narzedzia/wyslij.sh i narzedzia/porzadki-notatek.sh, gdy są, konto maestro przenosi do nazw
# <plik>.przed-instalatorem-$CZAS, bo umowa i narzędzia są w plikach roota $LIB/maestro, a CLAUDE.md w folderze
# sesji byłby drugą umową. Notatki, archiwum, archiwum notatek i klucze zostają nietknięte.
przejscie_plikow_maestro() {
  local plik
  for plik in CLAUDE.md narzedzia/wyslij.sh narzedzia/porzadki-notatek.sh; do
    if sudo -u maestro test -e "$OBS_DIR/$plik" || sudo -u maestro test -L "$OBS_DIR/$plik"; then
      sudo -u maestro mv -- "$OBS_DIR/$plik" "$OBS_DIR/$plik.przed-instalatorem-$CZAS" \
        || przerwij "Konto maestro nie może przenieść $OBS_DIR/$plik do kopii."
      gotowe "dawny plik Maestro $OBS_DIR/$plik przeniesiony do $OBS_DIR/$plik.przed-instalatorem-$CZAS (jest w $LIB/maestro)"
    fi
  done
}

# przejscie_skilli_maestro: tryb użytkownika. Konto maestro przenosi każdy osobisty skill Maestro
# z SKILLE_MAESTRO z ~/.claude/skills do $OBS_DIR/skille-przed-instalatorem-$CZAS/: skille porzadki-notatek i
# opis-zmiany są w $ZARZADZANE, a skille autora u użytkownika nie ma; kopia w folderze skilli dalej byłaby skillem. Przeniesienie
# ustawia ZMIANA_SKILLA=1 (restart sesji w etapie 7). Inne skille zostają.
przejscie_skilli_maestro() {
  local skill kopia="$OBS_DIR/skille-przed-instalatorem-$CZAS" przeniesione=0
  for skill in "${SKILLE_MAESTRO[@]}"; do
    if sudo -u maestro test -e "$OBS_SKILLE/$skill" || sudo -u maestro test -L "$OBS_SKILLE/$skill"; then
      if [ "$przeniesione" = 0 ]; then
        sudo -u maestro mkdir -p -- "$kopia"
      fi
      sudo -u maestro mv -- "$OBS_SKILLE/$skill" "$kopia/$skill" \
        || przerwij "Konto maestro nie może przenieść skilla $OBS_SKILLE/$skill do $kopia."
      przeniesione=1
      ZMIANA_SKILLA=1
      gotowe "osobisty skill Maestro $skill przeniesiony z $OBS_SKILLE do $kopia"
    fi
  done
}

# retencja_kopii_skilla <folder skilla>: tryb autora (higiena H3). Konto maestro usuwa z folderu skilla Maestro
# wszystkie kopie SKILL.md.przed-instalatorem-* poza najnowszą według nazwy (czas w nazwie), bo każda instalacja
# ze zmienionym skillem dokłada kopię. Inne pliki folderu, także ręczne kopie Maestro, zostają.
retencja_kopii_skilla() {
  local folder="$1" kopie kopia
  kopie=$(sudo -u maestro find "$folder" -maxdepth 1 -type f -name 'SKILL.md.przed-instalatorem-*' -printf '%f\n') \
    || przerwij "Konto maestro nie może odczytać kopii skilla w $folder."
  kopie=$(printf '%s\n' "$kopie" | LC_ALL=C sort | sed '$d')
  while IFS= read -r kopia; do
    [ -n "$kopia" ] || continue
    sudo -u maestro rm -f -- "$folder/$kopia" \
      || przerwij "Konto maestro nie może usunąć starszej kopii skilla $folder/$kopia."
    gotowe "starsza kopia skilla Maestro $folder/$kopia usunięta (zostaje najnowsza)"
  done <<< "$kopie"
}

przejscie_plikow_maestro
gotowe "umowa i narzędzia Maestro w plikach roota $LIB/maestro"

# Skille Maestro w trybie autora (osobiste skille Claude Code konta maestro, SKILLE_MAESTRO): wzór zastępuje
# inną treść, poprzednia wersja zostaje jako kopia zapasowa, a ze starszych kopii zostaje najnowsza
# (retencja_kopii_skilla). Nowy albo zmieniony skill restartuje sesję Maestro
# w etapie 7, bo działająca sesja Claude Code nie widzi folderu skilli, którego nie było przy jej starcie. W trybie
# użytkownika osobiste skille Maestro wychodzą z folderu skilli (przejscie_skilli_maestro).
ZMIANA_SKILLA=0
if [ "$TRYB" = autor ]; then
  for skill in "${SKILLE_MAESTRO[@]}"; do
    sudo -u maestro mkdir -p "$OBS_SKILLE/$skill"
  done
  for skill in "${SKILLE_MAESTRO[@]}"; do
    if sudo -u maestro test -f "$OBS_SKILLE/$skill/SKILL.md"; then
      if sudo -u maestro cmp -s - "$OBS_SKILLE/$skill/SKILL.md" \
        < "$POBRANE/maestro/skills/$skill/SKILL.md"; then
        gotowe "skill Maestro $skill równy wzorowi"
      else
        KOPIA="$OBS_SKILLE/$skill/SKILL.md.przed-instalatorem-$(date +%Y%m%d-%H%M%S)"
        sudo -u maestro cp "$OBS_SKILLE/$skill/SKILL.md" "$KOPIA"
        sudo -u maestro tee "$OBS_SKILLE/$skill/SKILL.md" \
          < "$POBRANE/maestro/skills/$skill/SKILL.md" > /dev/null
        ZMIANA_SKILLA=1
        gotowe "skill Maestro $skill zastąpiony wzorem; poprzednia wersja w $KOPIA"
      fi
    else
      sudo -u maestro tee "$OBS_SKILLE/$skill/SKILL.md" \
        < "$POBRANE/maestro/skills/$skill/SKILL.md" > /dev/null
      ZMIANA_SKILLA=1
      gotowe "skill Maestro $skill zapisany"
    fi
    retencja_kopii_skilla "$OBS_SKILLE/$skill"
  done
else
  przejscie_skilli_maestro
fi

# Folder serwera i projektów do odczytu, w trybie autora także laboratorium, a w trybie użytkownika zestaw Factory
# ($foldery); zapis narzędziami plikowymi tylko w skrzynce, a w projektach i w trybie autora w laboratorium reguła deny
# dla Edit ($zakazy). Inne wpisy permissions zostają, nowe dochodzą bez duplikatów, a znika każdy wpis z folderem
# $SERWER/zaufane z v1.0.4, każdy folder konta factory spoza $foldery w additionalDirectories (w trybie użytkownika
# także laboratorium), każda reguła allow z folderem konta factory i w trybie użytkownika reguła deny laboratorium.
# Zapis narzędziami plikowymi także w archiwum notatek, bez pytania (umowa, „Pamięć”). Narzędzie dziennika decyzji
# ($dziennik) biegnie bez pytania: reguła Bash(…) obejmuje też narzędzie Monitor (dokumentacja Claude Code, „Tools
# reference”), którym Maestro je uruchamia przy każdej decyzji człowieka (umowa, „Pamięć”). Dwa haki uruchamiają
# sprawdzenie notatek z $LIB/maestro/narzedzia bez duplikatu: SessionStart przy każdym starcie sesji (także
# wznowieniu i po kompaktowaniu) i UserPromptSubmit z --co-miesiac raz na miesiąc kalendarzowy; polecenia z dawną
# ścieżką narzędzia w folderze Maestro znikają, a inne haki zostają. W obu trybach blok PreToolUse z matcherem
# $matcher_pokazania uruchamia hak kierunku ($pokazanie) przed wysłaniem opisu zmiany do Factory, a po nim osobny blok
# PreToolUse z matcherem $matcher_upowaznienia uruchamia sprawdzenie upoważnienia ($upowaznienie) przed wysłaniem
# decyzji Maestro z upoważnienia człowieka; każdy dochodzi raz, bez ruszania innych bloków.
ARGI_USTAWIEN=(--arg notatki "$NOTATKI" --arg serwer "$SERWER" --arg skrzynka "$SKRZYNKA" --arg zaufane "$SERWER/zaufane"
  --arg lab "$LAB_DIR" --arg projekty "$FAB_HOME/projekty" --arg dom "$FAB_HOME"
  --arg zestaw "$ZESTAW" --arg tryb "$TRYB"
  --arg porzadki "$LIB/maestro/narzedzia/porzadki-notatek.sh"
  --arg porzadki_miesiac "$LIB/maestro/narzedzia/porzadki-notatek.sh --co-miesiac"
  --arg stary_porzadki "$OBS_DIR/narzedzia/porzadki-notatek.sh"
  --arg stary_porzadki_miesiac "$OBS_DIR/narzedzia/porzadki-notatek.sh --co-miesiac"
  --arg pokazanie "$LIB/maestro/narzedzia/pokazanie-szkicu.py"
  --arg matcher_pokazania "Bash|Monitor|Agent"
  --arg upowaznienie "$LIB/maestro/narzedzia/upowaznienie.py"
  --arg matcher_upowaznienia "Bash|Monitor"
  --arg dziennik "Bash($LIB/maestro/narzedzia/dziennik-decyzji.py *)"
  --arg archiwum_notatek "$ARCHIWUM_NOTATEK")
WARUNEK_USTAWIEN='(if $tryb == "autor" then [$serwer, $lab, $projekty] else [$serwer, $projekty, $zestaw] end) as $foldery
  | ((if $tryb == "autor" then ["Edit(/\($lab)/**)"] else [] end) + ["Edit(/\($projekty)/**)"]) as $zakazy
  | .cleanupPeriodDays == 1825 and .autoMemoryDirectory == $notatki
  and .inputNeededNotifEnabled == true and .agentPushNotifEnabled == true and .remoteControlAtStartup == true
  and ($foldery - (.permissions.additionalDirectories // []) | length == 0)
  and ([.permissions.additionalDirectories[]? | select(type == "string" and (. == $dom or startswith($dom + "/")))
      | select(. as $f | any($foldery[]; . == $f) | not)] | length == 0)
  and (["Edit(/\($skrzynka)/**)", "Edit(/\($archiwum_notatek)/**)", $dziennik] - (.permissions.allow // [])
    | length == 0)
  and ([.permissions.allow[]? | select(contains($zaufane) or contains($dom))] | length == 0)
  and ($zakazy - (.permissions.deny // []) | length == 0)
  and ($tryb == "autor" or (any(.permissions.deny[]?; . == "Edit(/\($lab)/**)") | not))
  and any(.hooks.SessionStart[]?.hooks[]?; .type == "command" and .command == $porzadki)
  and any(.hooks.UserPromptSubmit[]?.hooks[]?; .type == "command" and .command == $porzadki_miesiac)
  and (any(.hooks.SessionStart[]?.hooks[]?; .type == "command" and .command == $stary_porzadki) | not)
  and (any(.hooks.UserPromptSubmit[]?.hooks[]?; .type == "command" and .command == $stary_porzadki_miesiac) | not)
  and any(.hooks.PreToolUse[]?; .matcher == $matcher_pokazania
    and any(.hooks[]?; .type == "command" and .command == $pokazanie))
  and any(.hooks.PreToolUse[]?; .matcher == $matcher_upowaznienia
    and any(.hooks[]?; .type == "command" and .command == $upowaznienie))'
FILTR_USTAWIEN='(if $tryb == "autor" then [$serwer, $lab, $projekty] else [$serwer, $projekty, $zestaw] end) as $foldery
  | ((if $tryb == "autor" then ["Edit(/\($lab)/**)"] else [] end) + ["Edit(/\($projekty)/**)"]) as $zakazy
  | . + {cleanupPeriodDays: 1825, autoMemoryDirectory: $notatki,
  inputNeededNotifEnabled: true, agentPushNotifEnabled: true, remoteControlAtStartup: true}
  | .permissions = (.permissions // {})
  | .permissions.additionalDirectories = ((.permissions.additionalDirectories // [])
      | map(select((type == "string" and (. == $dom or startswith($dom + "/"))
          and (. as $f | any($foldery[]; . == $f) | not)) | not))
        as $a | $a + ($foldery - $a))
  | .permissions.allow = ((.permissions.allow // []) | map(select((contains($zaufane) or contains($dom)) | not)) as $a
      | $a + (["Edit(/\($skrzynka)/**)", "Edit(/\($archiwum_notatek)/**)", $dziennik] - $a))
  | .permissions.deny = ((.permissions.deny // []) | map(select((. == "Edit(/\($lab)/**)" and $tryb != "autor") | not))
      as $a | $a + ($zakazy - $a))
  | .hooks = (.hooks // {})
  | .hooks.SessionStart = ((.hooks.SessionStart // [])
      | map(if any(.hooks[]?; .type == "command" and .command == $stary_porzadki)
          then (.hooks |= map(select((.type == "command" and .command == $stary_porzadki) | not)))
            | select(.hooks | length > 0)
          else . end) as $s
      | if any($s[]?.hooks[]?; .type == "command" and .command == $porzadki) then $s
        else $s + [{hooks: [{type: "command", command: $porzadki}]}] end)
  | .hooks.UserPromptSubmit = ((.hooks.UserPromptSubmit // [])
      | map(if any(.hooks[]?; .type == "command" and .command == $stary_porzadki_miesiac)
          then (.hooks |= map(select((.type == "command" and .command == $stary_porzadki_miesiac) | not)))
            | select(.hooks | length > 0)
          else . end) as $s
      | if any($s[]?.hooks[]?; .type == "command" and .command == $porzadki_miesiac) then $s
        else $s + [{hooks: [{type: "command", command: $porzadki_miesiac}]}] end)
  | .hooks.PreToolUse = ((.hooks.PreToolUse // [])
      | if any(.[]?; .matcher == $matcher_pokazania
          and any(.hooks[]?; .type == "command" and .command == $pokazanie)) then .
        else . + [{matcher: $matcher_pokazania, hooks: [{type: "command", command: $pokazanie}]}] end
      | if any(.[]?; .matcher == $matcher_upowaznienia
          and any(.hooks[]?; .type == "command" and .command == $upowaznienie)) then .
        else . + [{matcher: $matcher_upowaznienia, hooks: [{type: "command", command: $upowaznienie}]}] end)'
if ! sudo -u maestro test -s "$OBS_SETTINGS"; then
  printf '{}\n' | sudo -u maestro tee "$OBS_SETTINGS" > /dev/null
fi
if sudo -u maestro jq -e "${ARGI_USTAWIEN[@]}" "$WARUNEK_USTAWIEN" "$OBS_SETTINGS" > /dev/null 2>&1; then
  gotowe "ustawienia Claude Code Maestro już są"
else
  if ! sudo -u maestro jq "${ARGI_USTAWIEN[@]}" "$FILTR_USTAWIEN" "$OBS_SETTINGS" > "$TMP/settings.json"; then
    przerwij "Ustawienia Claude Code Maestro (.claude/settings.json) nie są poprawnym JSON-em."
  fi
  sudo -u maestro tee "$OBS_SETTINGS" < "$TMP/settings.json" > /dev/null
  gotowe "ustawienia Claude Code Maestro scalone (inne klucze bez zmian)"
fi

# Zaufanie folderu Maestro i koniec wprowadzenia: bez tego sesja bez terminala się zatrzyma.
WARUNEK_STANU='.hasCompletedOnboarding == true and .projects[$folder].hasTrustDialogAccepted == true'
FILTR_STANU='.hasCompletedOnboarding = true | .projects[$folder].hasTrustDialogAccepted = true'
if ! sudo -u maestro test -s "$OBS_STAN"; then
  printf '{}\n' | sudo -u maestro tee "$OBS_STAN" > /dev/null
fi
if sudo -u maestro jq -e --arg folder "$OBS_DIR" "$WARUNEK_STANU" "$OBS_STAN" > /dev/null 2>&1; then
  gotowe "zaufanie folderu Maestro już jest"
else
  if ! sudo -u maestro jq --arg folder "$OBS_DIR" "$FILTR_STANU" "$OBS_STAN" > "$TMP/claude.json"; then
    przerwij "Stan Claude Code Maestro (.claude.json) nie jest poprawnym JSON-em."
  fi
  sudo -u maestro tee "$OBS_STAN" < "$TMP/claude.json" > /dev/null
  gotowe "zaufanie folderu Maestro zapisane (inne klucze bez zmian)"
fi

# --- 7. usługa Maestro ---------------------------------------------------------------------------------

etap 7 "Usługa sesji Maestro"
ZMIANA_USLUGI=0
if zainstaluj_plik "$POBRANE/maestro.service" "$JEDNOSTKI/maestro.service" 0644; then
  ZMIANA_USLUGI=1
  systemctl daemon-reload
fi
systemctl enable maestro.service > /dev/null 2>&1 || przerwij "Nie mogę włączyć usługi maestro.service."
if { [ "$ZMIANA_USLUGI" -eq 1 ] || [ "$ZMIANA_SKILLA" -eq 1 ] || [ "$ZMIANA_SERWERA" -eq 1 ]; } \
  && systemctl is-active --quiet maestro.service; then
  systemctl restart maestro.service || napisz "  Uwaga: usługa maestro.service nie wystartowała; szczegóły na liście sprawdzeń."
else
  systemctl start maestro.service || napisz "  Uwaga: usługa maestro.service nie wystartowała; szczegóły na liście sprawdzeń."
fi

ekran_maestro() {
  sudo -u maestro tmux capture-pane -p -t maestro 2> /dev/null || true
}

PYTANIE=0
for _ in $(seq 1 20); do
  sleep 1
  case "$(ekran_maestro)" in
    *"(y/n)"*)
      PYTANIE=1
      break
      ;;
  esac
done
if [ "$PYTANIE" -eq 1 ]; then
  napisz "  Sesja Maestro czeka na jednorazową odpowiedź. Ekran sesji:"
  ekran_maestro | tail -n 8 | tee -a "$LOG"
  napisz "  Po Enterze instalator otworzy ekran sesji poleceniem:"
  napisz "    sudo -u maestro tmux attach -t maestro"
  napisz "  Wpisz y i Enter, potem naciśnij Ctrl-b, a następnie d, żeby wrócić do instalatora."
  read -r _ || true
  sudo -u maestro tmux attach -t maestro || true
fi
if pgrep -u maestro -f remote-control > /dev/null; then
  gotowe "sesja Maestro działa z Remote Control"
else
  napisz "  Uwaga: brak procesu remote-control. Ekran sesji:"
  ekran_maestro | tail -n 8 | tee -a "$LOG"
  napisz "  Sprawdź: sudo -u maestro tmux attach -t maestro (wyjście: Ctrl-b, potem d)."
fi

# --- 8. retencja archiwum ----------------------------------------------------------------------------------

etap 8 "Codzienna retencja archiwum Maestro (bez notatek i archiwum notatek)"
ZMIANA_RETENCJI=0
if zainstaluj_plik "$POBRANE/maestro-retencja.service" \
  "$JEDNOSTKI/maestro-retencja.service" 0644; then
  ZMIANA_RETENCJI=1
fi
if zainstaluj_plik "$POBRANE/maestro-retencja.timer" \
  "$JEDNOSTKI/maestro-retencja.timer" 0644; then
  ZMIANA_RETENCJI=1
fi
if [ "$ZMIANA_RETENCJI" -eq 1 ]; then
  systemctl daemon-reload
fi
systemctl enable --now maestro-retencja.timer > /dev/null 2>&1 \
  || przerwij "Nie mogę włączyć zadania maestro-retencja.timer."
gotowe "zadanie retencji włączone (pliki archiwum starsze niż 1825 dni, czyli 5 lat; notatki i archiwum notatek zostają)"

# --- 9. pliki Factory ---------------------------------------------------------------------------------------

etap 9 "Pliki Factory"

# skille_laboratorium: nazwy folderów skilli klonu, po jednej w linii (czyta konto factory).
skille_laboratorium() {
  sudo -u factory -H find "$LAB_DIR/skills" -mindepth 1 -maxdepth 1 -type d -printf '%f\n'
}

# skille_zainstalowane: nazwy skilli, które instalator skopiował wcześniej, po jednej w linii: linie zapisu
# $FAB_SKILLE_ZAPIS; bez zapisu, gdy klon był przed tym uruchomieniem (KLON_BYL=1), nazwy folderów skills/<nazwa>/
# z historii klonu (instalacje sprzed zapisu); na świeżym klonie nic. Czyta konto factory; błąd gita daje kod 1.
skille_zainstalowane() {
  local historia
  if sudo -u factory -H test -f "$FAB_SKILLE_ZAPIS"; then
    sudo -u factory -H cat -- "$FAB_SKILLE_ZAPIS"
  elif [ "${KLON_BYL:-0}" = 1 ]; then
    historia=$(sudo -u factory -H git -C "$LAB_DIR" log --format= --name-only -- skills/) || return 1
    printf '%s\n' "$historia" | awk -F/ 'NF > 2 && $1 == "skills" { print $2 }' | sort -u
  fi
}

# skille_factory: folder każdego skilla laboratorium w ~/.claude/skills konta factory zastępuje kopia z klonu.
# Potem usuwa folder albo dowiązanie każdego skilla ze skille_zainstalowane, którego klon już nie ma, i wypisuje
# każdy usunięty; nazwa spoza wzoru ^[A-Za-z0-9][A-Za-z0-9._-]*$ (np. z „..” albo „/”) nie jest usuwana. Na końcu
# zapis $FAB_SKILLE_ZAPIS dostaje nazwy skilli klonu (plik tymczasowy i mv). Usuwanie i zapis tylko wtedy, gdy klon
# stoi na gałęzi master: gałąź zmiany zatrzymanej przed scaleniem nie usuwa skilla, który master dalej uruchamia.
# Inne foldery zostają. Kopiuje, usuwa i zapisuje konto factory.
skille_factory() {
  local lista wczesniej nazwa nowy_zapis galaz
  lista=$(skille_laboratorium) || przerwij "Nie mogę odczytać skilli laboratorium w $LAB_DIR/skills."
  [ -n "$lista" ] || przerwij "Laboratorium nie ma skilli w $LAB_DIR/skills."
  wczesniej=$(skille_zainstalowane) \
    || przerwij "Nie mogę odczytać skilli, które instalator skopiował wcześniej ($FAB_SKILLE_ZAPIS albo historia skills/ w $LAB_DIR)."
  sudo -u factory -H mkdir -p "$FAB_SKILLE"
  while IFS= read -r nazwa; do
    sudo -u factory -H rm -rf -- "$FAB_SKILLE/$nazwa"
    sudo -u factory -H cp -R -- "$LAB_DIR/skills/$nazwa" "$FAB_SKILLE/$nazwa"
  done <<< "$lista"
  galaz=$(sudo -u factory -H git -C "$LAB_DIR" symbolic-ref --short -q HEAD) || galaz=""
  if [ "$galaz" != master ]; then
    gotowe "skille spoza klonu nie są usuwane: klon laboratorium nie jest na gałęzi master (${galaz:-odłączony HEAD})"
    gotowe "skille laboratorium skopiowane do $FAB_SKILLE"
    return 0
  fi
  while IFS= read -r nazwa; do
    [[ "$nazwa" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || continue
    if grep -qxF -- "$nazwa" <<< "$lista"; then
      continue
    fi
    if sudo -u factory -H test -e "$FAB_SKILLE/$nazwa" || sudo -u factory -H test -L "$FAB_SKILLE/$nazwa"; then
      sudo -u factory -H rm -rf -- "$FAB_SKILLE/$nazwa"
      gotowe "usunięty skill $nazwa: Factory go zainstalowała, a laboratorium go już nie ma"
    fi
  done <<< "$wczesniej"
  sudo -u factory -H mkdir -p -- "${FAB_SKILLE_ZAPIS%/*}"
  nowy_zapis=$(sudo -u factory -H mktemp -- "$FAB_SKILLE_ZAPIS.XXXXXX") \
    || przerwij "Nie mogę zapisać listy skilli w ${FAB_SKILLE_ZAPIS%/*}."
  printf '%s\n' "$lista" | sudo -u factory -H tee -- "$nowy_zapis" > /dev/null
  sudo -u factory -H mv -f -- "$nowy_zapis" "$FAB_SKILLE_ZAPIS"
  gotowe "skille laboratorium skopiowane do $FAB_SKILLE"
}

# Hak startu sesji konta factory w bloku jak w docs/start-projektu.md; inne klucze zostają, bez duplikatu. Polecenie
# haka z folderu Factory drugiego trybu ($stary) znika, a blok, który miał tylko je, znika razem z nim.
WARUNEK_HAKA='any(.hooks.SessionStart[]?.hooks[]?; .type == "command" and .command == $polecenie)
  and (any(.hooks.SessionStart[]?.hooks[]?; .type == "command" and .command == $stary) | not)'
FILTR_HAKA='.hooks = (.hooks // {})
  | .hooks.SessionStart = (((.hooks.SessionStart // [])
      | map(if any(.hooks[]?; .type == "command" and .command == $stary)
          then (.hooks |= map(select((.type == "command" and .command == $stary) | not))) | select(.hooks | length > 0)
          else . end)) as $s
      | if any($s[]?.hooks[]?; .type == "command" and .command == $polecenie) then $s
        else $s + [{hooks: [{type: "command", command: $polecenie}]}] end)'

# ustawienia_factory: hak startu sesji z folderu Factory trybu (HAK_FACTORY) w ~/.claude/settings.json konta factory
# (pusty {}, gdy pliku nie ma), bez polecenia haka drugiego trybu (HAK_INNEGO_TRYBU); niepoprawny JSON przerywa
# instalator.
ustawienia_factory() {
  sudo -u factory -H mkdir -p "$FAB_HOME/.claude"
  if ! sudo -u factory -H test -s "$FAB_SETTINGS"; then
    printf '{}\n' | sudo -u factory -H tee "$FAB_SETTINGS" > /dev/null
  fi
  if sudo -u factory -H jq -e --arg polecenie "$HAK_FACTORY" --arg stary "$HAK_INNEGO_TRYBU" "$WARUNEK_HAKA" \
    "$FAB_SETTINGS" > /dev/null 2>&1; then
    gotowe "hak startu sesji w ustawieniach Claude Code konta factory już jest"
    return 0
  fi
  if ! sudo -u factory -H jq --arg polecenie "$HAK_FACTORY" --arg stary "$HAK_INNEGO_TRYBU" "$FILTR_HAKA" \
    "$FAB_SETTINGS" > "$TMP/settings-factory.json"; then
    przerwij "Ustawienia Claude Code konta factory (.claude/settings.json) nie są poprawnym JSON-em."
  fi
  sudo -u factory -H tee "$FAB_SETTINGS" < "$TMP/settings-factory.json" > /dev/null
  gotowe "hak startu sesji z $FOLDER_FACTORY w ustawieniach Claude Code konta factory (inne klucze bez zmian)"
}

# przejscie_skilli_factory: tryb użytkownika. Konto factory przenosi każdy skill ze skille_zainstalowane (zapis
# $FAB_SKILLE_ZAPIS, a bez zapisu historia skills/ klonu sprzed tego uruchomienia) z ~/.claude/skills do
# ~/.local/state/factory/skille-przed-instalatorem-$CZAS/, bo skille Factory są już w $ZARZADZANE, a kopia w folderze
# skilli dalej byłaby skillem. Potem usuwa zapis. Nazwa spoza wzoru ^[A-Za-z0-9][A-Za-z0-9._-]*$ zostaje; inne foldery
# skilli, projekty i klon zostają.
przejscie_skilli_factory() {
  local nazwy nazwa kopia="$FAB_HOME/.local/state/factory/skille-przed-instalatorem-$CZAS" przeniesione=0
  nazwy=$(skille_zainstalowane) \
    || przerwij "Nie mogę odczytać skilli, które instalator skopiował wcześniej ($FAB_SKILLE_ZAPIS albo historia skills/ w $LAB_DIR)."
  while IFS= read -r nazwa; do
    [[ "$nazwa" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || continue
    if sudo -u factory -H test -e "$FAB_SKILLE/$nazwa" || sudo -u factory -H test -L "$FAB_SKILLE/$nazwa"; then
      if [ "$przeniesione" = 0 ]; then
        sudo -u factory -H mkdir -p -- "$kopia"
      fi
      sudo -u factory -H mv -- "$FAB_SKILLE/$nazwa" "$kopia/$nazwa" \
        || przerwij "Konto factory nie może przenieść skilla $FAB_SKILLE/$nazwa do $kopia."
      przeniesione=1
      gotowe "kopia skilla Factory $nazwa przeniesiona z $FAB_SKILLE do $kopia"
    fi
  done <<< "$nazwy"
  sudo -u factory -H rm -f -- "$FAB_SKILLE_ZAPIS"
}

# zestaw_factory: tryb użytkownika. Wzór zestawu to archiwum rozpakowane w $TMP/zestaw przed pobraniem plików: z wydania
# WERSJA (archiwum_z_wydania) albo z --zestaw (archiwum_z_opcji). drzewo_roota kładzie zestaw w $ZESTAW i skille zestawu
# ze skillami Maestro porzadki-notatek i opis-zmiany z pobranych plików w $ZARZADZANE.
zestaw_factory() {
  [ -d "$TMP/zestaw/skills" ] || przerwij "Zestaw Factory nie ma folderu skills."
  [ ! -e "$TMP/zestaw/skills/porzadki-notatek" ] || przerwij "Zestaw Factory ma skill porzadki-notatek, który jest skillem Maestro."
  [ ! -e "$TMP/zestaw/skills/opis-zmiany" ] || przerwij "Zestaw Factory ma skill opis-zmiany, który jest skillem Maestro."
  mkdir -p -- "$TMP/zarzadzane/porzadki-notatek" "$TMP/zarzadzane/opis-zmiany"
  cp -R -- "$TMP/zestaw/skills/." "$TMP/zarzadzane/"
  cp -- "$POBRANE/maestro/skills/porzadki-notatek/SKILL.md" "$TMP/zarzadzane/porzadki-notatek/SKILL.md"
  cp -- "$POBRANE/maestro/skills/opis-zmiany/SKILL.md" "$TMP/zarzadzane/opis-zmiany/SKILL.md"
  folder_systemu "${ZARZADZANE%/.claude/skills}" root:root 0755
  drzewo_roota "$TMP/zestaw" "$ZESTAW" zestaw
  drzewo_roota "$TMP/zarzadzane" "$ZARZADZANE" zarzadzane
  gotowe "zestaw Factory $(head -n 1 -- "$ZESTAW/WERSJA") w $ZESTAW, skille Factory w $ZARZADZANE"
}

# tozsamosc_gita: gdy konto factory nie ma globalnej tożsamości gita (user.name), ustawia ją: w trybie autora z lokalnej
# konfiguracji klonu laboratorium, w trybie użytkownika z konta GitHub Factory (login i adres
# <id>+<login>@users.noreply.github.com). Bez źródła wypisuje uwagę i nic nie zmienia. Czyta i zapisuje konto factory.
tozsamosc_gita() {
  local nazwa="" adres="" konto=""
  if [ -n "$(sudo -u factory -H git config --global user.name 2> /dev/null || true)" ]; then
    gotowe "globalna tożsamość gita konta factory już jest"
    return 0
  fi
  if [ "$TRYB" = autor ]; then
    nazwa=$(sudo -u factory -H git -C "$LAB_DIR" config --local user.name 2> /dev/null) || nazwa=""
    adres=$(sudo -u factory -H git -C "$LAB_DIR" config --local user.email 2> /dev/null) || adres=""
  else
    konto=$(sudo -u factory -H gh api user --jq '"\(.id) \(.login)"' 2> /dev/null) || konto=""
    if [[ "$konto" =~ ^([0-9]+)\ ([A-Za-z0-9-]+)$ ]]; then
      nazwa="${BASH_REMATCH[2]}"
      adres="${BASH_REMATCH[1]}+${BASH_REMATCH[2]}@users.noreply.github.com"
    fi
  fi
  if [ -z "$nazwa" ] || [ -z "$adres" ]; then
    napisz "  Uwaga: konto factory nie ma globalnej tożsamości gita i nie mam jej źródła; ustaw ją: sudo -u factory -H git config --global user.name <nazwa> i user.email <adres>."
    return 0
  fi
  sudo -u factory -H git config --global user.name "$nazwa"
  sudo -u factory -H git config --global user.email "$adres"
  gotowe "globalna tożsamość gita konta factory ustawiona ($nazwa)"
}

if [ "$TRYB" = autor ]; then
  if sudo -u factory test -d "$LAB_DIR/.git"; then
    KLON_BYL=1
    gotowe "klon laboratorium już jest (bez pobierania zmian)"
  else
    KLON_BYL=0
    if [ -z "${LAB_REPO:-}" ]; then
      LOGIN_GITHUB=$(sudo -u factory gh api user --jq .login)
      LAB_REPO="$LOGIN_GITHUB/fabryka"
    fi
    if ! sudo -u factory gh repo view "$LAB_REPO" > /dev/null 2>&1; then
      napisz "  Nie widzę repozytorium $LAB_REPO na koncie GitHub Factory."
      read -r -p "  Podaj repozytorium laboratorium (właściciel/nazwa): " LAB_REPO || true
      if ! sudo -u factory gh repo view "$LAB_REPO" > /dev/null 2>&1; then
        przerwij "Repozytorium $LAB_REPO nie jest dostępne dla konta GitHub Factory."
      fi
    fi
    sudo -u factory git clone "https://github.com/${LAB_REPO}.git" "$LAB_DIR"
    gotowe "laboratorium sklonowane z $LAB_REPO"
  fi
  if [ -n "$ZESTAW_PLIK" ]; then
    napisz "  Uwaga: w trybie autora Factory działa z klonu laboratorium; archiwum zestawu $ZESTAW_PLIK nie jest kładzione."
  fi
  skille_factory
else
  if sudo -u factory test -d "$LAB_DIR/.git"; then
    KLON_BYL=1
  else
    KLON_BYL=0
  fi
  zestaw_factory
  # Etap 7 startuje sesję Maestro przed $ZARZADZANE (skille porzadki-notatek i opis-zmiany), a działająca sesja
  # nie widzi folderu skilli, którego nie było przy jej starcie: zmiana drzewa $ZARZADZANE restartuje sesję.
  if [ "$DRZEWO_ZMIENIONE" -eq 1 ] && systemctl is-active --quiet maestro.service; then
    systemctl restart maestro.service || napisz "  Uwaga: usługa maestro.service nie wystartowała; szczegóły na liście sprawdzeń."
  fi
  przejscie_skilli_factory
fi
ustawienia_factory
tozsamosc_gita

# Folder projektów aplikacji konta factory (maestro czyta go przez grupę factory); zakłada go konto factory.
sudo -u factory mkdir -p "$FAB_HOME/projekty"
gotowe "folder $FAB_HOME/projekty jest"

# --- 10. lista sprawdzeń -----------------------------------------------------------------------------------

etap 10 "Lista sprawdzeń"
DZIALA=0
NIE_DZIALA=0

# sprawdz <opis> <co sprawdzić, gdy nie działa> <polecenie...>
sprawdz() {
  local opis="$1" rada="$2"
  shift 2
  if "$@" > /dev/null 2>&1; then
    napisz "  działa:     $opis"
    DZIALA=$((DZIALA + 1))
  else
    napisz "  nie działa: $opis. Sprawdź: $rada"
    NIE_DZIALA=$((NIE_DZIALA + 1))
  fi
}

factory_nie_widzi_maestro() {
  ! sudo -u factory ls "$OBS_HOME" && ! sudo -u factory test -w "$OBS_HOME"
}

# maestro_czyta_laboratorium: maestro czyta CLAUDE.md folderu Factory trybu (klon laboratorium w trybie autora,
# zestaw w trybie użytkownika) i folder projektów.
maestro_czyta_laboratorium() {
  sudo -u maestro cat "$FOLDER_FACTORY/CLAUDE.md" > /dev/null && sudo -u maestro ls "$FAB_HOME/projekty" > /dev/null
}

regula_sudo_maestro() {
  local wynik reguly
  wynik=$(sudo -l -U maestro 2>&1) || return 1
  reguly=$(printf '%s\n' "$wynik" | grep -E '^[[:space:]]+\(' | sed 's/^[[:space:]]*//') || return 1
  [ "$reguly" = "(factory) NOPASSWD: $LIB/start-factory.sh" ]
}

maestro_bez_pelnego_sudo() {
  ! sudo -u maestro sudo -n true
}

factory_bez_sudo() {
  local wynik
  # Dodatni sygnał: błąd sudo -l albo nieznany format wyjścia to "nie działa", a nie "działa".
  wynik=$(LC_ALL=C sudo -l -U factory 2>&1 || true)
  case "$wynik" in
    *"is not allowed to run sudo"*) ;;
    *) return 1 ;;
  esac
  ! printf '%s\n' "$wynik" | grep -qE '^[[:space:]]+\('
}

remote_control_maestro() {
  pgrep -u maestro -f remote-control > /dev/null || return 1
  # Proces startuje z --remote-control w wierszu polecenia, zanim sesja odpowie na pytanie (y/n).
  case "$(ekran_maestro)" in
    *"(y/n)"*) return 1 ;;
  esac
  return 0
}

grupy_kont() {
  ! w_grupie factory sudo && ! w_grupie factory docker && w_grupie maestro factory
}

docker_bez_roota() {
  local opcje
  opcje=$(jako_factory_z_sesja env "DOCKER_HOST=unix://$FAB_RUN/docker.sock" docker info --format '{{.SecurityOptions}}') \
    || return 1
  case "$opcje" in
    *rootless*) return 0 ;;
  esac
  return 1
}

# przegladarka_testow: dodatni sygnał; konto factory zapisuje próbny plik w swoim folderze tymczasowym w /tmp,
# a kontener obrazu przeglądarki bez sieci otwiera go z dysku z parametrem w adresie: --dump-dom ma tekst parametru,
# a --screenshot daje plik PNG. Folder sprząta konto factory; root nie otwiera ścieżek pod /home.
przegladarka_testow() {
  local folder dom naglowek wynik=1
  folder=$(sudo -u factory mktemp -d /tmp/factory-przegladarka.XXXXXX) || return 1
  if printf '%s' "$PROBA_PRZEGLADARKI" | sudo -u factory tee "$folder/proba.html" > /dev/null \
    && dom=$(docker_factory run --rm --network none -v "$folder:/m:ro" "$OBRAZ_PRZEGLADARKI" "$PRZEGLADARKA" \
      --no-sandbox --dump-dom 'file:///m/proba.html?state=proba') \
    && docker_factory run --rm --network none -v "$folder:/m" "$OBRAZ_PRZEGLADARKI" "$PRZEGLADARKA" \
      --no-sandbox --hide-scrollbars --window-size=1280,800 --screenshot=/m/proba.png 'file:///m/proba.html?state=proba' \
    && naglowek=$(sudo -u factory head -c 8 "$folder/proba.png" | od -An -tx1 | tr -d ' \n'); then
    case "$dom" in
      *"<body>proba</body>"*) [ "$naglowek" = "89504e470d0a1a0a" ] && wynik=0 ;;
    esac
  fi
  sudo -u factory rm -rf -- "$folder"
  return "$wynik"
}

# kontener_projektu_bez_kluczy: dodatni sygnał; kontener obrazu projektu bez sieci z montowaniami scripts/kontener.py
# (folder kodu do zapisu, .git i .claude tylko do odczytu, HOME w /tmp) widzi swój .git, a nie widzi loginu GitHuba,
# loginu Claude ani kluczy konta factory. Folder próbny w /tmp zakłada i sprząta konto factory.
kontener_projektu_bez_kluczy() {
  local folder wynik=1
  folder=$(sudo -u factory mktemp -d /tmp/factory-projekt.XXXXXX) || return 1
  if sudo -u factory mkdir "$folder/.git" \
    && docker_factory run --rm --network none -w "$folder" -v "$folder:$folder" -v "$folder/.git:$folder/.git:ro" \
      --tmpfs "$folder/.claude:ro" -e HOME=/tmp "$OBRAZ_PROJEKTU" sh -c \
      'test -d "$1/.git" && ! test -e "$2/.config/gh" && ! test -e "$2/.claude" && ! test -e "$2/.secrets"' \
      sh "$folder" "$FAB_HOME"; then
    wynik=0
  fi
  sudo -u factory rm -rf -- "$folder"
  return "$wynik"
}

klon_laboratorium() {
  sudo -u factory git -C "$LAB_DIR" status --porcelain > /dev/null
}

# skille_factory_rowne_klonowi: dodatni sygnał; kod 0 tylko, gdy klon ma skille i folder każdego z nich
# w ~/.claude/skills konta factory ma tę samą treść.
skille_factory_rowne_klonowi() {
  local lista nazwa
  lista=$(skille_laboratorium) || return 1
  [ -n "$lista" ] || return 1
  while IFS= read -r nazwa; do
    sudo -u factory -H diff -r -q -- "$LAB_DIR/skills/$nazwa" "$FAB_SKILLE/$nazwa" > /dev/null || return 1
  done <<< "$lista"
}

# drzewo_rowne_wzorowi <cel> <nazwa>: dodatni sygnał; cel jest folderem (nie dowiązaniem), a jego sumy (sumy_drzewa)
# równają się liście $WZORY/<nazwa>.sumy ostatnio położonego wzoru.
drzewo_rowne_wzorowi() {
  local stan
  [ -s "$WZORY/$2.sumy" ] && [ -d "$1" ] && [ ! -L "$1" ] || return 1
  stan=$(sumy_drzewa "$1") || return 1
  [ -n "$stan" ] && [ "$stan" = "$(cat -- "$WZORY/$2.sumy")" ]
}

# root_bez_zapisu_innych <folder>: dodatni sygnał; folder (nie dowiązanie) i każdy plik i folder w nim należą do
# root:root bez zapisu dla grupy i innych, a każdy folder nadrzędny aż do / należy do roota bez zapisu dla grupy
# i innych.
root_bez_zapisu_innych() {
  local folder="$1" lista linia nadrzedny
  [ -d "$folder" ] && [ ! -L "$folder" ] || return 1
  lista=$(find "$folder" -print0 | xargs -0 stat -c '%u:%g %a') || return 1
  [ -n "$lista" ] || return 1
  while IFS= read -r linia; do
    [ "${linia%% *}" = "0:0" ] || return 1
    [ $((8#${linia#* } & 8#022)) -eq 0 ] || return 1
  done <<< "$lista"
  nadrzedny=$(dirname -- "$folder")
  while :; do
    linia=$(stat -c '%u:%g %a' -- "$nadrzedny") || return 1
    [ "${linia%%:*}" = 0 ] || return 1
    [ $((8#${linia#* } & 8#022)) -eq 0 ] || return 1
    [ "$nadrzedny" != / ] || break
    nadrzedny=$(dirname -- "$nadrzedny")
  done
}

# konto_nie_zmienia_zestawu <konto>: dodatni sygnał czterech warunków. Root kładzie w $ZESTAW plik próbny i w
# $ZARZADZANE folder próbny skilla; konto nie tworzy nowego pliku w zestawie, nie dopisuje do pliku próbnego, nie usuwa
# go i nie zmienia nazwy folderu skilla. Kod 0 tylko, gdy zachodzą wszystkie cztery; próby sprząta root.
konto_nie_zmienia_zestawu() {
  local konto="$1" wynik=0
  local probny="$ZESTAW/.proba-roota-$$" nowy="$ZESTAW/.proba-$1-$$" skill="$ZARZADZANE/.proba-roota-$$"
  [ -d "$ZESTAW" ] && [ -d "$ZARZADZANE" ] || return 1
  printf 'proba\n' > "$probny" || return 1
  if ! mkdir -- "$skill"; then
    rm -f -- "$probny"
    return 1
  fi
  if sudo -u "$konto" touch "$nowy" 2> /dev/null; then
    wynik=1
  fi
  if sudo -u "$konto" tee -a "$probny" < /dev/null > /dev/null 2>&1; then
    wynik=1
  fi
  sudo -u "$konto" rm -f "$probny" 2> /dev/null || true
  if [ ! -e "$probny" ]; then
    wynik=1
  fi
  if sudo -u "$konto" mv "$skill" "$skill.nowa" 2> /dev/null; then
    wynik=1
  fi
  rm -rf -- "$probny" "$nowy" "$skill" "$skill.nowa"
  return "$wynik"
}

# konto_czyta_zestaw <konto>: konto czyta $ZESTAW/CLAUDE.md i SKILL.md pierwszego skilla w $ZARZADZANE.
konto_czyta_zestaw() {
  local skill
  skill=$(find "$ZARZADZANE" -mindepth 2 -maxdepth 2 -name SKILL.md -print -quit) || return 1
  [ -n "$skill" ] || return 1
  sudo -u "$1" cat "$ZESTAW/CLAUDE.md" > /dev/null && sudo -u "$1" cat "$skill" > /dev/null
}

hak_factory() {
  sudo -u factory -H jq -e --arg polecenie "$HAK_FACTORY" --arg stary "$HAK_INNEGO_TRYBU" "$WARUNEK_HAKA" \
    "$FAB_SETTINGS" > /dev/null
}

# bez_zaufanych: folderu $SERWER/zaufane z v1.0.4 nie ma (ani dowiązania o tej nazwie).
bez_zaufanych() {
  [ ! -e "$SERWER/zaufane" ] && [ ! -L "$SERWER/zaufane" ]
}

# plik_serwera <plik w $LIB> <wzór>: dodatni sygnał; plik (nie dowiązanie) należy do root:root bez zapisu dla grupy
# i innych, ma treść wzoru, a konto maestro go czyta.
plik_serwera() {
  local prawa
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  prawa=$(stat -c '%u:%g %a' -- "$1") || return 1
  [ "${prawa%% *}" = "0:0" ] || return 1
  [ $((8#${prawa#* } & 8#022)) -eq 0 ] || return 1
  cmp -s -- "$2" "$1" && sudo -u maestro test -r "$1"
}

# umowa_rowna_wzorowi: umowa Maestro w $LIB/maestro/CLAUDE.md to wzór trybu (w trybie autora z dodatkiem autora).
umowa_rowna_wzorowi() {
  plik_serwera "$LIB/maestro/CLAUDE.md" "$WZOR_SERWERA/maestro/CLAUDE.md"
}

wyslij_rowny_wzorowi() {
  plik_serwera "$LIB/maestro/narzedzia/wyslij.sh" "$POBRANE/maestro/narzedzia/wyslij.sh" \
    && sudo -u maestro test -x "$LIB/maestro/narzedzia/wyslij.sh"
}

porzadki_notatek_rowne_wzorowi() {
  plik_serwera "$LIB/maestro/narzedzia/porzadki-notatek.sh" "$POBRANE/maestro/narzedzia/porzadki-notatek.sh" \
    && sudo -u maestro test -x "$LIB/maestro/narzedzia/porzadki-notatek.sh"
}

pokazanie_szkicu_rowne_wzorowi() {
  plik_serwera "$LIB/maestro/narzedzia/pokazanie-szkicu.py" "$POBRANE/maestro/narzedzia/pokazanie-szkicu.py" \
    && sudo -u maestro test -x "$LIB/maestro/narzedzia/pokazanie-szkicu.py"
}

upowaznienie_rowne_wzorowi() {
  plik_serwera "$LIB/maestro/narzedzia/upowaznienie.py" "$POBRANE/maestro/narzedzia/upowaznienie.py" \
    && sudo -u maestro test -x "$LIB/maestro/narzedzia/upowaznienie.py"
}

# maestro_nie_zmienia_umowy: dodatni sygnał czterech warunków. Root kładzie w $LIB/maestro plik próbny; konto
# maestro nie dopisuje do umowy ani do pliku próbnego, nie usuwa pliku próbnego i nie tworzy nowego pliku obok
# umowy. Kod 0 tylko, gdy zachodzą wszystkie cztery; próby sprząta root.
maestro_nie_zmienia_umowy() {
  local folder="$LIB/maestro" wynik=0
  local probny="$LIB/maestro/.proba-roota-$$" nowy="$LIB/maestro/.proba-maestro-$$"
  [ -f "$folder/CLAUDE.md" ] || return 1
  printf 'proba\n' > "$probny" || return 1
  if sudo -u maestro tee -a "$folder/CLAUDE.md" < /dev/null > /dev/null 2>&1; then
    wynik=1
  fi
  if sudo -u maestro tee -a "$probny" < /dev/null > /dev/null 2>&1; then
    wynik=1
  fi
  sudo -u maestro rm -f "$probny" 2> /dev/null || true
  if [ ! -e "$probny" ]; then
    wynik=1
  fi
  if sudo -u maestro touch "$nowy" 2> /dev/null; then
    wynik=1
  fi
  rm -f -- "$probny" "$nowy"
  return "$wynik"
}

# maestro_bez_skilli_autora: tryb użytkownika, dodatni sygnał; konto maestro czyta swój folder skilli (albo
# folder domowy, gdy folderu skilli nie ma), a w nim nie ma żadnego skilla z SKILLE_AUTORA.
maestro_bez_skilli_autora() {
  local lista skill
  if sudo -u maestro test -d "$OBS_SKILLE"; then
    lista=$(sudo -u maestro find "$OBS_SKILLE" -mindepth 1 -maxdepth 1 -printf '%f\n') || return 1
  else
    sudo -u maestro test -d "$OBS_HOME" || return 1
    lista=""
  fi
  for skill in "${SKILLE_AUTORA[@]}"; do
    if grep -qxF -- "$skill" <<< "$lista"; then
      return 1
    fi
  done
}

# skill_maestro_rowny_wzorowi <nazwa>: skill Maestro z SKILLE_MAESTRO ma treść pobranego wzoru.
skill_maestro_rowny_wzorowi() {
  sudo -u maestro cmp -s - "$OBS_SKILLE/$1/SKILL.md" \
    < "$POBRANE/maestro/skills/$1/SKILL.md"
}

ustawienia_maestro() {
  sudo -u maestro jq -e "${ARGI_USTAWIEN[@]}" "$WARUNEK_USTAWIEN" "$OBS_SETTINGS" > /dev/null \
    && sudo -u maestro jq -e --arg folder "$OBS_DIR" "$WARUNEK_STANU" "$OBS_STAN" > /dev/null
}

# tylko_maestro_pisze <folder>: dodatni sygnał czterech warunków. Maestro tworzy plik próbny, factory
# nie tworzy nowego pliku, nie dopisuje do próbnego i nie usuwa go, maestro go usuwa. Kod 0 tylko, gdy
# zachodzą wszystkie cztery; plik, który factory wbrew oczekiwaniu zapisała, sprząta root.
tylko_maestro_pisze() {
  local folder="$1" wynik=0
  local probny="$folder/.proba-maestro-$$" nowy="$folder/.proba-factory-$$"
  if ! sudo -u maestro touch "$probny" 2> /dev/null; then
    return 1
  fi
  if sudo -u factory touch "$nowy" 2> /dev/null; then
    wynik=1
    rm -f "$nowy"
  fi
  if sudo -u factory tee -a "$probny" < /dev/null > /dev/null 2>&1; then
    wynik=1
  fi
  sudo -u factory rm -f "$probny" 2> /dev/null || true
  if ! sudo -u maestro test -e "$probny"; then
    wynik=1
  fi
  if ! sudo -u maestro rm "$probny" 2> /dev/null; then
    wynik=1
    rm -f "$probny"
  fi
  return "$wynik"
}

# klucze_maestro: dodatni sygnał; folder kluczy Maestro ma tryb 0700 (czyta go konto maestro), a konto
# factory go nie czyta. Root nie otwiera ścieżek pod /home.
klucze_maestro() {
  local tryb
  tryb=$(sudo -u maestro stat -c %a "$OBS_DIR/klucze") || return 1
  [ "$tryb" = "700" ] || return 1
  ! sudo -u factory test -r "$OBS_DIR/klucze"
}

# maestro_przekazuje_factory <folder>: dodatni sygnał czterech warunków. Folder ma właściciela maestro:factory
# i tryb 2770; maestro tworzy plik próbny z umask 027 pod losową nazwą jednym otwarciem, które nie idzie za
# dowiązaniem (O_CREAT|O_EXCL|O_NOFOLLOW; nazwa nie stoi w argumentach procesu), factory go czyta i usuwa, a pliku
# potem nie ma. Kod 0 tylko, gdy zachodzą wszystkie cztery; plik, który został po próbie, sprząta root.
maestro_przekazuje_factory() {
  local folder="$1" wynik=0 prawa probny
  local tworz='import os, secrets, sys
p = os.path.join(sys.argv[1], ".proba-przekazania-" + secrets.token_hex(8))
os.close(os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o640))
print(p)'
  prawa=$(stat -c '%U:%G %a' "$folder") || return 1
  [ "$prawa" = "maestro:factory 2770" ] || return 1
  if ! probny=$( (umask 027; sudo -u maestro python3 -I -c "$tworz" "$folder") 2> /dev/null); then
    return 1
  fi
  case "$probny" in
    "$folder"/.proba-przekazania-*) ;;
    *) return 1 ;;
  esac
  if ! sudo -u factory cat "$probny" > /dev/null 2>&1; then
    wynik=1
  fi
  if ! sudo -u factory rm -f "$probny" 2> /dev/null; then
    wynik=1
  fi
  if [ -e "$probny" ] || [ -L "$probny" ]; then
    wynik=1
    rm -f "$probny"
  fi
  return "$wynik"
}

# ocena_w_skrzynce <folder> <konto>: dodatni sygnał trzech warunków. Konto maestro zapisuje w folderze plik próbny
# pod losową nazwą jednym otwarciem, które nie idzie za dowiązaniem, tak jak plik oceny Maestro
# (ocena-<change-id>.md, zapisany narzędziem Write); konto factory otwiera go bez podążania za dowiązaniem i widzi
# zwykły plik z treścią próby, którego właścicielem jest <konto> (tak sprawdza ocenę ocena_problem w
# scripts/przebieg_rozmowy.py laboratorium); maestro go potem usuwa. Kod 0 tylko, gdy zachodzą wszystkie trzy;
# plik, który został po próbie, sprząta root.
ocena_w_skrzynce() {
  local folder="$1" konto="$2" wynik=0 probny
  local tworz='import os, secrets, sys
p = os.path.join(sys.argv[1], ".proba-oceny-" + secrets.token_hex(8))
fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
os.write(fd, b"commit: proba\n")
os.close(fd)
print(p)'
  local czytaj='import os, pwd, stat, sys
fd = os.open(sys.argv[1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
info = os.fstat(fd)
dane = os.read(fd, 64)
os.close(fd)
wlasciciel = pwd.getpwnam(sys.argv[2]).pw_uid
sys.exit(0 if stat.S_ISREG(info.st_mode) and info.st_uid == wlasciciel and dane == b"commit: proba\n" else 1)'
  if ! probny=$(sudo -u maestro python3 -I -c "$tworz" "$folder" 2> /dev/null); then
    return 1
  fi
  case "$probny" in
    "$folder"/.proba-oceny-*) ;;
    *) return 1 ;;
  esac
  if ! sudo -u factory python3 -I -c "$czytaj" "$probny" "$konto" 2> /dev/null; then
    wynik=1
  fi
  if ! sudo -u maestro rm -f "$probny" 2> /dev/null; then
    wynik=1
  fi
  if [ -e "$probny" ] || [ -L "$probny" ]; then
    wynik=1
    rm -f "$probny"
  fi
  return "$wynik"
}

gitleaks_w_wersji_szablonu() {
  local wynik
  wynik=$(sudo -u factory gitleaks version 2>&1) || return 1
  case "$wynik" in
    *"$GITLEAKS_WERSJA"*) return 0 ;;
  esac
  return 1
}

mise_w_wersji_instalatora() {
  local wynik
  wynik=$(sudo -u factory mise --version 2>&1) || return 1
  case "$wynik" in
    *"$MISE_WERSJA"*) return 0 ;;
  esac
  return 1
}

umask_kont() {
  local konto
  for konto in factory maestro; do
    case "$(getent passwd "$konto" | cut -d: -f5)" in
      *umask=022*) ;;
      *) return 1 ;;
    esac
  done
}

# zapora_tylko_ssh: zapora włączona, domyślna zasada wejścia deny albo reject i reguła wejścia ALLOW albo LIMIT dla
# każdego portu SSH z `sshd -T`. Instalator nie zmienia zasad włączonej zapory, więc otwarte wejście daje tu „nie
# działa”. Pola w nawiasach po porcie (nazwa profilu `(OpenSSH)`, `(v6)`, `(OpenSSH (v6))`) są pomijane, a reguła
# z kierunkiem OUT się nie liczy (sprawa 39 backlogu: fałszywe „nie działa” przy regule SSH z profilu).
zapora_tylko_ssh() {
  local porty port stan
  porty=$(porty_ssh) || return 1
  stan=$(LC_ALL=C ufw status verbose) || return 1
  grep -qx 'Status: active' <<< "$stan" || return 1
  grep -qE '^Default: (deny|reject) \(incoming\)' <<< "$stan" || return 1
  for port in $porty; do
    printf '%s\n' "$stan" | awk -v p="$port" '
      $1 == p || $1 == p "/tcp" {
        i = 2; glebokosc = 0
        while (i <= NF && (glebokosc > 0 || substr($i, 1, 1) == "(")) {
          glebokosc += gsub(/\(/, "(", $i) - gsub(/\)/, ")", $i); i++
        }
        if (($i == "ALLOW" || $i == "LIMIT") && $(i + 1) != "OUT") jest = 1
      }
      END { exit !jest }' || return 1
  done
}

sprawdz "konto factory nie czyta i nie zmienia katalogu Maestro" \
  "tryb 0700 katalogu $OBS_HOME (ls -ld $OBS_HOME)" factory_nie_widzi_maestro
sprawdz "Maestro czyta pliki Factory i projektów" \
  "tryb 0750 katalogu $FAB_HOME, grupę factory Maestro (id maestro), plik $FOLDER_FACTORY/CLAUDE.md i folder $FAB_HOME/projekty" \
  maestro_czyta_laboratorium
sprawdz "jedyna reguła sudo Maestro to skrypt startowy Factory" \
  "sudo -l -U maestro i plik $SUDOERS_CEL" regula_sudo_maestro
sprawdz "Maestro nie ma pełnego sudo" "sudo -l -U maestro" maestro_bez_pelnego_sudo
sprawdz "konto factory nie ma reguł sudo" "sudo -l -U factory i pliki w /etc/sudoers.d" factory_bez_sudo
sprawdz "grupy: factory poza sudo i docker, maestro w grupie factory" "id factory i id maestro" grupy_kont
sprawdz "Claude Maestro zalogowany" "uruchom instalator ponownie i zaloguj konto" \
  sudo -u maestro "$OBS_CLAUDE" auth status
sprawdz "Claude Factory zalogowany" "uruchom instalator ponownie i zaloguj konto" \
  sudo -u factory "$FAB_CLAUDE" auth status
sprawdz "GitHub Factory zalogowany" "sudo -u factory gh auth status" sudo -u factory gh auth status
sprawdz "Docker bez roota na koncie factory" "systemctl --user status docker na koncie factory" docker_bez_roota
sprawdz "przeglądarka do testów aplikacji otwiera bez sieci próbny plik z parametrem w adresie i robi jego zrzut" \
  "obraz przeglądarki na koncie factory (docker image inspect $OBRAZ_PRZEGLADARKI); uruchom instalator ponownie" \
  przegladarka_testow
sprawdz "kontener projektu nie widzi loginu GitHuba, loginu Claude ani kluczy konta factory" \
  "obraz projektu na koncie factory (docker image inspect $OBRAZ_PROJEKTU); uruchom instalator ponownie" \
  kontener_projektu_bez_kluczy
sprawdz "mise dla konta factory ($MISE_WERSJA)" \
  "sudo -u factory mise --version i plik /usr/local/bin/mise" mise_w_wersji_instalatora
sprawdz "gitleaks w wersji GITLEAKS_WERSJA ($GITLEAKS_WERSJA)" \
  "sudo -u factory gitleaks version i plik /usr/local/bin/gitleaks" gitleaks_w_wersji_szablonu
if [ "$TRYB" = autor ]; then
  sprawdz "laboratorium sklonowane" "folder $LAB_DIR" klon_laboratorium
  sprawdz "skille laboratorium w ~/.claude/skills konta factory równe klonowi" \
    "foldery $LAB_DIR/skills i $FAB_SKILLE (uruchom instalator ponownie)" skille_factory_rowne_klonowi
else
  sprawdz "zestaw Factory w $ZESTAW równy wzorowi" "uruchom instalator ponownie (przywróci zestaw)" \
    drzewo_rowne_wzorowi "$ZESTAW" zestaw
  sprawdz "skille Factory w $ZARZADZANE równe wzorowi" "uruchom instalator ponownie (przywróci skille)" \
    drzewo_rowne_wzorowi "$ZARZADZANE" zarzadzane
  sprawdz "zestaw Factory i jego foldery nadrzędne należą do roota bez zapisu dla grupy i innych" \
    "ls -ld $ZESTAW i find $ZESTAW ! -user root" root_bez_zapisu_innych "$ZESTAW"
  sprawdz "skille Factory i ich foldery nadrzędne należą do roota bez zapisu dla grupy i innych" \
    "ls -ld $ZARZADZANE i find $ZARZADZANE ! -user root" root_bez_zapisu_innych "$ZARZADZANE"
  for konto in factory maestro; do
    sprawdz "konto $konto nie tworzy, nie zmienia i nie usuwa plików zestawu ani nie zmienia nazwy folderu skilla" \
      "właściciel root i tryby $ZESTAW i $ZARZADZANE (ls -ld)" konto_nie_zmienia_zestawu "$konto"
    sprawdz "konto $konto czyta zestaw Factory i skille Factory" \
      "tryby $ZESTAW i $ZARZADZANE (ls -ld)" konto_czyta_zestaw "$konto"
  done
  sprawdz "w ~/.claude/skills Maestro nie ma skilli autora (${SKILLE_AUTORA[*]})" \
    "folder $OBS_SKILLE (sudo -u maestro ls $OBS_SKILLE); uruchom instalator ponownie" maestro_bez_skilli_autora
fi
sprawdz "hak startu sesji z $FOLDER_FACTORY w ustawieniach Claude Code konta factory" "plik $FAB_SETTINGS" hak_factory
sprawdz "umowa Maestro równa wzorowi" "plik $LIB/maestro/CLAUDE.md (ls -l)" \
  umowa_rowna_wzorowi
sprawdz "konto maestro nie zmienia umowy" "właściciel root i tryby $LIB/maestro (ls -ld)" \
  maestro_nie_zmienia_umowy
sprawdz "narzędzie wysyłania Maestro równe wzorowi i wykonywalne" \
  "plik $LIB/maestro/narzedzia/wyslij.sh (ls -l)" wyslij_rowny_wzorowi
sprawdz "narzędzie sprawdzenia notatek Maestro równe wzorowi i wykonywalne" \
  "plik $LIB/maestro/narzedzia/porzadki-notatek.sh (ls -l)" porzadki_notatek_rowne_wzorowi
sprawdz "narzędzie sprawdzenia pokazania szkicu Maestro równe wzorowi i wykonywalne" \
  "plik $LIB/maestro/narzedzia/pokazanie-szkicu.py (ls -l)" pokazanie_szkicu_rowne_wzorowi
sprawdz "narzędzie sprawdzenia upoważnienia Maestro równe wzorowi i wykonywalne" \
  "plik $LIB/maestro/narzedzia/upowaznienie.py (ls -l)" upowaznienie_rowne_wzorowi
sprawdz "folder archiwum notatek jest" "sudo -u maestro ls -ld $ARCHIWUM_NOTATEK" \
  sudo -u maestro test -d "$ARCHIWUM_NOTATEK"
if [ "$TRYB" = autor ]; then
  for skill in "${SKILLE_MAESTRO[@]}"; do
    sprawdz "skill Maestro $skill równy wzorowi" "plik $OBS_SKILLE/$skill/SKILL.md" \
      skill_maestro_rowny_wzorowi "$skill"
  done
fi
sprawdz "ustawienia Claude Code Maestro" "pliki $OBS_SETTINGS i $OBS_STAN" ustawienia_maestro
sprawdz "usługa maestro.service działa" "systemctl status maestro.service" \
  systemctl is-active --quiet maestro.service
sprawdz "zadanie retencji archiwum włączone" "systemctl list-timers maestro-retencja.timer" \
  systemctl is-active --quiet maestro-retencja.timer
sprawdz "proces remote-control Maestro działa i nie czeka na pytanie (y/n)" \
  "sudo -u maestro tmux attach -t maestro (wpisz y, wyjście: Ctrl-b, potem d)" remote_control_maestro
sprawdz "umask 022 kont factory i maestro" "pole GECOS: getent passwd factory maestro" umask_kont
sprawdz "skrzynkę pisze i czyści tylko maestro, factory nie zapisuje ani nie usuwa" \
  "właściciel maestro:factory i tryb 2750 folderu $SKRZYNKA (ls -ld $SKRZYNKA)" tylko_maestro_pisze "$SKRZYNKA"
sprawdz "ocenę Maestro w skrzynce czyta konto factory, a jej właścicielem jest maestro" \
  "właściciel maestro:factory i tryb 2750 folderu $SKRZYNKA (ls -ld $SKRZYNKA) i umask 022 Maestro" \
  ocena_w_skrzynce "$SKRZYNKA" maestro
sprawdz "klucze Maestro 0700, factory ich nie czyta" \
  "tryb 0700 folderu $OBS_DIR/klucze (sudo -u maestro ls -ld $OBS_DIR/klucze)" klucze_maestro
sprawdz "przekazanie: maestro kładzie, factory czyta i usuwa" \
  "właściciel maestro:factory i tryb 2770 folderu $PRZEKAZANIE (ls -ld $PRZEKAZANIE)" \
  maestro_przekazuje_factory "$PRZEKAZANIE"
sprawdz "folderu $SERWER/zaufane z v1.0.4 nie ma" "ls -ld $SERWER/zaufane" bez_zaufanych
sprawdz "Maestro uruchamia skrypt startowy Factory" "plik $SUDOERS_CEL i $LIB/start-factory.sh" \
  sudo -u maestro sudo -n -u factory "$LIB/start-factory.sh"
sprawdz "zapora włączona, wejście domyślnie zamknięte i otwarte dla SSH" \
  "LC_ALL=C ufw status verbose (domyślna zasada wejścia deny i reguła ALLOW portu SSH) i sshd -T | grep '^port'" \
  zapora_tylko_ssh

napisz ""
napisz "Wynik: działa $DZIALA, nie działa $NIE_DZIALA."
napisz "Otwórz Claude Desktop, zakładka Code, sesja »maestro«."
if [ "$NIE_DZIALA" -eq 0 ]; then
  exit 0
fi
exit 1
