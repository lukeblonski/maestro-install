#!/usr/bin/env -S python3 -I
"""Dziennik decyzji człowieka w notatkach Maestro (umowa, „Pamięć”; zmiana pamiec-maestro, K3).

Maestro uruchamia narzędzie narzędziem Monitor przy każdej decyzji człowieka:

  dziennik-decyzji.py <fragment wiadomości> --nazwa <nazwa> --projekt <projekt> --rozumiem <rozumiem jako>
                      [--zastepuje <nazwa wpisu, który nowa decyzja zastępuje>]

Program sam znajduje zapis bieżącej rozmowy: <config>/projects/*/<CLAUDE_CODE_SESSION_ID>.jsonl, a bez tej zmiennej
najnowszy plik .jsonl folderu projektu bieżącego katalogu (<config>/projects/<katalog ze znakami spoza liter i cyfr
zamienionymi na ->/); <config> to CLAUDE_CONFIG_DIR albo ~/.claude. Bierze z niego najnowszą wiadomość człowieka,
która zawiera fragment (decyzja to ostatnia odpowiedź człowieka, a krótkie „Tak” wraca w długiej sesji):
wiadomość według od_czlowieka z upowaznienie.py z tego samego folderu albo odpowiedź z okienka pytań
(AskUserQuestion: toolUseResult.answers, a bez nich tekst wyniku narzędzia). Dopisuje do <notatki>/decyzje.md wpis
z nazwą, datą, projektem, „rozumiem jako”, odsyłaczem (plik zapisu i id wiadomości), stanem „obowiązuje” i cytatem:
pełnym tekstem wiadomości bez zmiany znaku, w bloku kodu z płotem dłuższym niż każdy ciąg ` w cytacie. Z --zastepuje
zmienia stan tamtego wpisu na „zastąpiona przez <nazwa>”. <notatki> to DZIENNIK_NOTATKI albo
/home/maestro/maestro/notatki.

Bez zapisu rozmowy, bez pasującej wiadomości, przy złym argumencie, nazwie,
która już jest w dzienniku, i wpisie do zastąpienia, którego nie ma albo który nie obowiązuje: komunikat na stderr,
kod 1 i dziennik bez zmian. Pustego cytatu program nigdy nie zapisuje. Pliki zapisu rozmowy są tylko czytane.
Odczyt i zapis dziennika idą pod blokadą <notatki>/.decyzje.lock, więc wywołania naraz nie gubią wpisów.
"""

import argparse
import datetime
import fcntl
import glob
import importlib.util
import json
import os
import re
import sys
import tempfile

NOTATKI = "/home/maestro/maestro/notatki"
PLIK = "decyzje.md"
BLOKADA = ".decyzje.lock"
NAGLOWEK = "# Dziennik decyzji"
STAN = "- Stan: "
OBOWIAZUJE = "obowiązuje"
ZASTAPIONA = "zastąpiona przez "
ID_SESJI = re.compile(r"^[A-Za-z0-9-]+$")


class Blad(Exception):
    """Błąd, po którym dziennik zostaje bez zmian."""


def modul_upowaznienia():
    """upowaznienie.py z folderu tego narzędzia jako moduł (python3 -I nie dodaje tego folderu do ścieżki), bez
    __pycache__ obok narzędzi."""
    sciezka = os.path.join(os.path.dirname(os.path.realpath(__file__)), "upowaznienie.py")
    spec = importlib.util.spec_from_file_location("upowaznienie_dziennika", sciezka)
    if spec is None or spec.loader is None:
        raise Blad(f"nie mogę wczytać {sciezka}")
    modul = importlib.util.module_from_spec(spec)
    sys.dont_write_bytecode = True
    try:
        spec.loader.exec_module(modul)
    except OSError as blad:
        raise Blad(f"nie mogę wczytać {sciezka}: {blad}") from blad
    return modul


def zapis_rozmowy(env, cwd):
    """Ścieżka zapisu bieżącej rozmowy."""
    config = env.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    projekty = os.path.join(config, "projects")
    sesja = env.get("CLAUDE_CODE_SESSION_ID")
    if sesja:
        if not ID_SESJI.match(sesja):
            raise Blad(f"zły identyfikator sesji CLAUDE_CODE_SESSION_ID: {sesja!r}")
        trafienia = sorted(glob.glob(os.path.join(glob.escape(projekty), "*", sesja + ".jsonl")))
        if len(trafienia) != 1:
            raise Blad(f"{len(trafienia)} zapisów rozmowy sesji {sesja} w {projekty} zamiast 1")
        return trafienia[0]
    folder = os.path.join(projekty, re.sub(r"[^A-Za-z0-9]", "-", cwd))
    pliki = [p for p in glob.glob(os.path.join(glob.escape(folder), "*.jsonl")) if os.path.isfile(p)]
    if not pliki:
        raise Blad(f"brak zapisu rozmowy w {folder}")
    return max(pliki, key=os.path.getmtime)


def wiadomosci_czlowieka(sciezka, upowaznienie):
    """[(id wiadomości, tekst)] wiadomości człowieka i odpowiedzi z okienka pytań, po kolei, bez wywołań z boku.
    Odpowiedzi z okienka czyta odpowiedzi_okienka z upowaznienie.py, ta sama funkcja co hak, tu z zapasowym
    czytaniem tekstu wyniku narzędzia."""
    pytania, wynik = set(), []
    try:
        with open(sciezka, encoding="utf-8") as plik:
            linie = plik.readlines()
    except (OSError, UnicodeDecodeError) as blad:
        raise Blad(f"nie mogę odczytać zapisu rozmowy {sciezka}: {blad}") from blad
    for nr, surowa in enumerate(linie, 1):
        try:
            linia = json.loads(surowa)
        except ValueError:
            continue
        if not isinstance(linia, dict) or linia.get("isSidechain") is True:
            continue
        wiadomosc = linia.get("message")
        tresc = wiadomosc.get("content") if isinstance(wiadomosc, dict) else None
        ident = linia.get("uuid") if isinstance(linia.get("uuid"), str) else f"linia {nr}"
        if linia.get("type") == "assistant" and isinstance(tresc, list):
            pytania.update(b.get("id") for b in tresc if isinstance(b, dict) and b.get("type") == "tool_use"
                           and b.get("name") == upowaznienie.PYTANIE and isinstance(b.get("id"), str))
            continue
        if linia.get("type") != "user" or tresc is None:
            continue
        if upowaznienie.od_czlowieka(linia, tresc):
            tekst = upowaznienie.tekst_tresci(tresc)
            if tekst:
                wynik.append((ident, tekst))
            continue
        wynik.extend((ident, odpowiedz) for odpowiedz in
                     upowaznienie.odpowiedzi_okienka(linia, tresc, pytania, zapas=True))
    return wynik


def plot(tekst):
    """Płot bloku kodu dłuższy niż każdy ciąg ` w tekście, co najmniej ```."""
    return "`" * max(3, max((len(c) for c in re.findall(r"`+", tekst)), default=0) + 1)


def wpis(nazwa, data, projekt, rozumiem, odsylacz, cytat):
    p = plot(cytat)
    return (f"## {nazwa}\n\n- Data: {data}\n- Projekt: {projekt}\n- Rozumiem jako: {rozumiem}\n"
            f"- Odsyłacz: {odsylacz}\n{STAN}{OBOWIAZUJE}\n\nCytat:\n\n{p}\n{cytat}\n{p}\n")


def wpisy(linie):
    """{nazwa: [numer linii stanu albo None]} nagłówków ## poza blokami kodu (lista, bo nazwa może się powtórzyć)."""
    wynik, biezaca, otwarty = {}, None, None
    for nr, linia in enumerate(linie):
        tekst = linia.rstrip("\n")
        if otwarty is not None:
            if re.fullmatch(r"`{%d,}[ \t]*" % otwarty, tekst):
                otwarty = None
            continue
        poczatek = re.match(r"(`{3,})", tekst)
        if poczatek:
            otwarty = len(poczatek.group(1))
            continue
        if tekst.startswith("## "):
            biezaca = tekst[3:]
            wynik.setdefault(biezaca, []).append(None)
        elif biezaca is not None and tekst.startswith(STAN) and wynik[biezaca][-1] is None:
            wynik[biezaca][-1] = nr
    return wynik


def jedna_linia(nazwa, wartosc):
    if not wartosc or not wartosc.strip() or "\n" in wartosc or "\r" in wartosc:
        raise Blad(f"{nazwa} musi być jedną niepustą linią")
    return wartosc


def zapisz(sciezka, tekst):
    """Zapis całego pliku naraz (plik tymczasowy w tym samym folderze i zamiana)."""
    tryb = os.stat(sciezka).st_mode & 0o7777 if os.path.exists(sciezka) else 0o644
    folder = os.path.dirname(sciezka)
    uchwyt, tymczasowy = tempfile.mkstemp(dir=folder, prefix=".decyzje-")
    try:
        with os.fdopen(uchwyt, "w", encoding="utf-8") as plik:
            plik.write(tekst)
        os.chmod(tymczasowy, tryb)
        os.replace(tymczasowy, sciezka)
    except BaseException:
        if os.path.exists(tymczasowy):
            os.unlink(tymczasowy)
        raise


def uruchom(argumenty, env, cwd, dzis):
    """Zapisuje wpis; zwraca linię wyniku. Każdy błąd to Blad przed zapisem."""
    fragment = argumenty.fragment
    if not fragment or not fragment.strip():
        raise Blad("pusty fragment wiadomości")
    nazwa = jedna_linia("--nazwa", argumenty.nazwa)
    projekt = jedna_linia("--projekt", argumenty.projekt)
    rozumiem = jedna_linia("--rozumiem", argumenty.rozumiem)
    zastepuje = jedna_linia("--zastepuje", argumenty.zastepuje) if argumenty.zastepuje is not None else None
    if zastepuje == nazwa:
        raise Blad("--zastepuje wskazuje ten sam wpis co --nazwa")
    notatki = env.get("DZIENNIK_NOTATKI") or NOTATKI
    if not os.path.isdir(notatki):
        raise Blad(f"brak folderu notatek {notatki}")
    dziennik = os.path.join(notatki, PLIK)
    # Odczyt, zmiana i zapis pod jedną blokadą: kilka decyzji z jednej wiadomości biegnie naraz przez Monitor,
    # a bez blokady późniejszy zapis zgubiłby wpis wcześniejszego.
    with open(os.path.join(notatki, BLOKADA), "a", encoding="utf-8") as blokada:
        fcntl.flock(blokada, fcntl.LOCK_EX)
        try:
            with open(dziennik, encoding="utf-8") as plik:
                linie = plik.readlines()
        except FileNotFoundError:
            linie = [NAGLOWEK + "\n"]
        except (OSError, UnicodeDecodeError) as blad:
            raise Blad(f"nie mogę odczytać {dziennik}: {blad}") from blad
        istniejace = wpisy(linie)
        if nazwa in istniejace:
            raise Blad(f"wpis „{nazwa}” już jest w {dziennik}; podaj inną nazwę")
        if zastepuje is not None:
            stany = istniejace.get(zastepuje, [])
            if len(stany) != 1 or stany[0] is None:
                raise Blad(f"w {dziennik} jest {len(stany)} wpisów „{zastepuje}” ze stanem zamiast 1")
            if linie[stany[0]].rstrip("\n") != STAN + OBOWIAZUJE:
                raise Blad(f"wpis „{zastepuje}” nie obowiązuje: {linie[stany[0]].strip()}")
            linie[stany[0]] = f"{STAN}{ZASTAPIONA}{nazwa}\n"
        sciezka_zapisu = zapis_rozmowy(env, cwd)
        pasujace = list(dict.fromkeys((i, t) for i, t in wiadomosci_czlowieka(sciezka_zapisu, modul_upowaznienia())
                                      if fragment in t))
        if not pasujace:
            raise Blad(f"żadna wiadomość człowieka w {sciezka_zapisu} nie zawiera fragmentu {fragment!r}")
        ident, cytat = pasujace[-1]
        tekst = "".join(linie)
        if tekst and not tekst.endswith("\n"):
            tekst += "\n"
        tekst += "\n" + wpis(nazwa, dzis, projekt, rozumiem, f"{sciezka_zapisu} · wiadomość {ident}", cytat)
        zapisz(dziennik, tekst)
        wynik = f"dziennik-decyzji: wpis „{nazwa}” zapisany w {dziennik}"
        if zastepuje is not None:
            wynik += f"; wpis „{zastepuje}” ma stan „{ZASTAPIONA}{nazwa}”"
        return wynik


def main(argv=None):
    parser = argparse.ArgumentParser(prog="dziennik-decyzji.py",
                                     description="Zapis decyzji człowieka z cytatem z zapisu rozmowy.")
    parser.add_argument("fragment",
                        help="fragment wiadomości człowieka; przy kilku pasujących narzędzie bierze najnowszą")
    parser.add_argument("--nazwa", required=True)
    parser.add_argument("--projekt", required=True)
    parser.add_argument("--rozumiem", required=True)
    parser.add_argument("--zastepuje")
    argumenty = parser.parse_args(argv)
    try:
        print(uruchom(argumenty, os.environ, os.getcwd(), datetime.date.today().isoformat()))
    except Blad as blad:
        print(f"dziennik-decyzji: {blad}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
