#!/usr/bin/env -S python3 -I
"""Hak PreToolUse konta Maestro w obu trybach: decyzja Maestro z upoważnienia człowieka idzie do Factory tylko przy
ważnym upoważnieniu potwierdzonym przez człowieka w zapisie rozmowy (zmiana upowaznienie-na-noc, K1), z rodzajem
nazwanym w tym upoważnieniu, a zgoda człowieka przekazana przez Maestro tylko ze słowami człowieka z zapisu rozmowy
(zmiana zgoda-z-gory-przez-maestro, K1, K2).

Wysyłka do Factory to wywołanie Monitor albo Bash z poleceniem
  <...>/wyslij.sh <plik wiadomości>                                   (bez `czekaj`) albo
  [sudo -n -u factory] <...>/start-factory.sh <id wiadomości>          (plik SKRZYNKA/<id wiadomości>.json).
Wysyłka z upoważnienia to wysyłka, której wiadomość JSON ma w polu tekst linię
`upoważnienie: <ID> [<rodzaj>[,<rodzaj>]] „<cytat>”` (ID według ID, rodzaje z RODZAJE po przecinku bez spacji,
cytat to słowa człowieka). Przechodzi (kod 0 bez wyjścia) tylko, gdy wszystkie warunki są prawdą:
  - ostatnia linia `upoważnienie: <ID>, <ID> do <RRRR-MM-DD GG:MM> <strefa IANA>[ rodzaje: <rodzaj>, <rodzaj>]` z
    bloku text wiadomości Maestro przed bieżącym wywołaniem nie jest `upoważnienie: brak` (wynik narzędzia, wejście
    narzędzia i wiadomość człowieka się nie liczą);
  - po tej linii jest wiadomość człowieka (wykluczenie jak w pokazanie-szkicu.py: wstawka systemu, wynik narzędzia,
    zdarzenie Monitora, raport agenta i zadanie z harmonogramu nie są człowiekiem; nieznane pochodzenie, np. Remote
    Control, jest; odpowiedź z okienka pytań, czyli wartości toolUseResult.answers wyniku bez błędu wcześniejszego
    wywołania AskUserQuestion, też jest);
  - ID wysyłki jest na liście tej linii, a teraz jest przed terminem w jego strefie;
  - każdy rodzaj wysyłki jest w końcówce `rodzaje:` tej linii (linia bez końcówki nie nazywa żadnego rodzaju, więc
    przepuszcza tylko wysyłkę bez rodzaju);
  - cytat jest fragmentem tekstu którejś wiadomości człowieka w zapisie;
  - wiadomość nie ma więcej linii `wybór:` niż linii `upoważnienie:` (decyzja z upoważnienia i zgoda człowieka idą
    osobnymi wiadomościami).
Wysyłka bez linii `upoważnienie:`, z liniami od `wybór:` (`wybór: <klucz> · <słowa>`), przechodzi tylko, gdy słowa
każdej z nich są fragmentem wiadomości człowieka (wpisanej albo z okienka pytań) po ostatnim wywołaniu
AskUserQuestion przed bieżącym wywołaniem: własna odpowiedź Maestro ani słowa ze starszej odpowiedzi nie są zgodą.
Inaczej odmowa (permissionDecision deny) z powodem, który nazywa niespełniony warunek. Odmowę dostaje też zła linia
wysyłki, wyboru albo upoważnienia (także z nieznanym rodzajem), nieznana strefa, nieczytelny zapis rozmowy albo plik
wiadomości, brak transcript_path, każdy błąd programu przy takim poleceniu i polecenie z wyslij.sh albo
start-factory.sh w postaci, której program nie rozpoznaje (np. bash -c, potok, ścieżka w zmiennej, kilka poleceń):
kontrola, która nie umie ocenić wejścia, odmawia. Końcowe `2>&1` po rozpoznanej postaci nie zmienia oceny: program
ocenia polecenie bez niego.

Rozpoznana postać bez linii `upoważnienie:` i `wybór:`, `wyslij.sh czekaj <id>`, `wyslij.sh przerwij <folder>
<zmiana>`, start-factory.sh bez identyfikatora i każde
wywołanie bez wyslij.sh i start-factory.sh w poleceniu: kod 0 bez wyjścia i bez czytania zapisu rozmowy. Program
nigdy nie kończy się kodem 2 i nigdy nie zwraca permissionDecision allow. Polecenie z wejścia haka jest tylko dzielone
na słowa, nigdy nie trafia do powłoki; pliki są tylko czytane.
"""

import datetime
import json
import os
import re
import shlex
import sys
import unicodedata
import zoneinfo

WYSLIJ = "wyslij.sh"
START = "start-factory.sh"
SKRZYNKA = "/var/lib/factory-serwer/skrzynka"
WYSLIJ_SERWERA = "/usr/local/lib/factory-serwer/maestro/narzedzia/wyslij.sh"
START_SERWERA = "/usr/local/lib/factory-serwer/start-factory.sh"
PRZEDROSTEK_SUDO = ["sudo", "-n", "-u", "factory"]
ZNACZNIK = "upoważnienie:"
# Linia, którą program traktuje jako linię upoważnienia: po spacjach i znakach nagłówka, listy, cytatu albo
# pogrubienia, bez względu na wielkość liter, także bez polskich znaków; jej postać sprawdza dopiero wzór niżej.
WZOR_ZNACZNIKA = re.compile(r"^[ \t>#*_\-]*upo(?:ważnienie|waznienie)\s*:", re.IGNORECASE)
ID = r"(?:[A-Z]+-\d+|start:[A-Za-z0-9._-]+)"
STREFA = r"[A-Za-z][A-Za-z0-9_+-]*(?:/[A-Za-z0-9_+-]+)*"
# Rodzaje upoważnienia (zmiana zgoda-z-gory-przez-maestro): zgoda na rundy, scalenie, przyjęcie ryzyka
# bezpieczeństwa, pliki zabezpieczeń i akceptacja pozycji wydzielonej z pozycji z listy.
RODZAJE = ("rundy", "scalenie", "bezpieczeństwo", "hamulce", "wydzielona")
RODZAJ = "(?:" + "|".join(RODZAJE) + ")"
WZOR_WYSYLKI = re.compile(r"^upoważnienie: (?P<id>" + ID + r")(?: (?P<rodzaje>" + RODZAJ + r"(?:," + RODZAJ
                          + r")*))? „(?P<cytat>.+)”$")
# Końcówka rodzajów łapie każde słowo, żeby linia z nieznanym rodzajem była zła, a nie bez rodzajów.
WZOR_UPOWAZNIENIA = re.compile(r"^upoważnienie: (?P<idy>" + ID + r"(?:, " + ID + r")*) do "
                               r"(?P<termin>\d{4}-\d{2}-\d{2} \d{2}:\d{2}) (?P<strefa>" + STREFA + r")"
                               r"(?: rodzaje: (?P<rodzaje>[^\s,]+(?:, [^\s,]+)*))?$")
BRAK = "upoważnienie: brak"
# Linia zgody przekazanej przez Maestro: hak bierze za nią każdą linię od słowa „wybór” z dwukropkiem po spacjach i
# znakach nagłówka, listy, cytatu albo pogrubienia, bez względu na wielkość liter, także bez polskich znaków, jak
# linię upoważnienia; postać `wybór: <klucz> · <słowa>` od początku linii (jak CONSENT_CHOICE w
# scripts/autopilot.py) sprawdza dopiero WZOR_WYBORU, a linia w innej postaci dostaje odmowę.
WZOR_LINII_WYBORU = re.compile(r"^[ \t>#*_\-]*wyb(?:ór|or)[ \t*_]*:", re.IGNORECASE)
WZOR_WYBORU = re.compile(r"^\s*wybór\s*:\s*\S(?:.*?\S)?\s*·\s*(?P<slowa>\S.*)$")
PYTANIE = "AskUserQuestion"
# Para pytanie=odpowiedź w tekście wyniku AskUserQuestion: "<pytanie>"="<odpowiedź>" (zapas dziennika decyzji).
PARA_ODPOWIEDZI = re.compile(r'"[^"]*"="([^"]*)"')
ID_WIADOMOSCI = re.compile(r"^[0-9]{8}-[0-9]{6}-[a-z0-9]{4}$")
# Słowo polecenia bez znaków powłoki: zmiennych, potoków, średników, globów, cudzysłowów w środku.
BEZPIECZNE_SLOWO = re.compile(r"^[A-Za-z0-9._/-]+$")
# Końcowe przekierowanie błędów do wyjścia, które Maestro dopisuje do wysyłki; nie zmienia wysyłanego pliku.
BLEDY_DO_WYJSCIA = "2>&1"
# Pochodzenie wiadomości, która nie jest od człowieka (zdarzenie Monitora, raport agenta, agent, zadanie z harmonogramu).
NIE_CZLOWIEK = {"task-notification", "task_notification", "peer", "scheduled"}
ZNACZNIK_POWIADOMIENIA = "<task-notification>"
CZEKA = "Pytanie z upoważnieniem czeka i nie idzie inną drogą: zapytaj człowieka albo popraw upoważnienie."
POSTAC = ("Zatrzymane: polecenie z wyslij.sh albo start-factory.sh w postaci, której program upoważnienia nie "
          f"rozpoznaje. Dozwolone postacie, bez potoku, zmiennych i innych poleceń: `{WYSLIJ_SERWERA} <plik "
          f"wiadomości>`, `{WYSLIJ_SERWERA} czekaj <id wiadomości>`, `{WYSLIJ_SERWERA} przerwij <folder> <zmiana>` "
          f"i `sudo -n -u factory {START_SERWERA} "
          "[<id wiadomości>]`.")
PONOW = ("Wyślij tę samą wiadomość jeszcze raz w dozwolonej postaci; decyzja z upoważnienia nie idzie inną "
         "drogą.")
WARUNEK = "Zatrzymane: decyzja z upoważnienia bez ważnego upoważnienia"
WARUNEK_WYBORU = "Zatrzymane: zgoda przekazana przez Maestro bez słów człowieka"
CZEKA_WYBOR = ("Zgoda czeka na człowieka i nie idzie inną drogą: zadaj pytanie okienkiem pytań i przekaż słowa jego "
               "odpowiedzi.")


class Odmowa(Exception):
    """Wywołanie dostaje odmowę z powodem z argumentu."""


def czytaj_plik(sciezka):
    try:
        with open(sciezka, encoding="utf-8") as plik:
            return plik.read()
    except (OSError, UnicodeDecodeError):
        return None


def linie_znacznika(tekst):
    """Linie tekstu, które program traktuje jako linie upoważnienia, bez spacji na brzegach."""
    return [linia.strip() for linia in tekst.splitlines() if WZOR_ZNACZNIKA.match(linia)]


BEZ_LINII = ([], [])


def wiadomosc_do_sprawdzenia(sciezka, czytaj):
    """(linie `upoważnienie:`, linie od `wybór:`) z pola tekst wiadomości JSON z pliku; ([], []) dla wiadomości bez
    nich albo pliku, który nie jest wiadomością (takiej wiadomości Factory nie przyjmie). Plik, którego nie da się
    przeczytać: odmowa."""
    tresc = czytaj(sciezka)
    if tresc is None:
        raise Odmowa(f"Zatrzymane: pliku wiadomości {sciezka} nie da się przeczytać, więc program upoważnienia nie "
                     f"sprawdzi, czy wiadomość niesie decyzję z upoważnienia. {CZEKA}")
    try:
        dane = json.loads(tresc)
    except ValueError:
        return BEZ_LINII
    tekst = dane.get("tekst") if isinstance(dane, dict) else None
    if not isinstance(tekst, str):
        return BEZ_LINII
    return (linie_znacznika(tekst),
            [linia.strip() for linia in tekst.splitlines() if WZOR_LINII_WYBORU.match(linia)])


def wysylka(nazwa, wejscie, cwd, czytaj=czytaj_plik, skrzynka=SKRZYNKA):
    """(linie `upoważnienie:`, linie `wybór:`) wiadomości, którą wywołanie wysyła do Factory (([], []) dla wywołania,
    które niczego do Factory nie wysyła). Polecenie z wyslij.sh albo start-factory.sh w nierozpoznanej postaci:
    odmowa."""
    if nazwa not in ("Monitor", "Bash") or not isinstance(wejscie, dict):
        return BEZ_LINII
    polecenie = wejscie.get("command")
    if not isinstance(polecenie, str) or (WYSLIJ not in polecenie and START not in polecenie):
        return BEZ_LINII
    try:
        slowa = shlex.split(polecenie)
    except ValueError as blad:
        raise Odmowa(f"{POSTAC} {PONOW}") from blad
    if slowa and slowa[-1] == BLEDY_DO_WYJSCIA:
        slowa = slowa[:-1]
    if not slowa or not all(BEZPIECZNE_SLOWO.match(slowo) for slowo in slowa):
        raise Odmowa(f"{POSTAC} {PONOW}")
    if os.path.basename(slowa[0]) == WYSLIJ:
        if (len(slowa) == 3 and slowa[1] == "czekaj") or (len(slowa) == 4 and slowa[1] == "przerwij"):
            # mala-zmiana-jednym-ciagiem, K2: przerwanie budowy niczego nie wysyła do Factory.
            return BEZ_LINII
        if len(slowa) == 2 and slowa[1] != "czekaj":
            sciezka = slowa[1]
            if not os.path.isabs(sciezka) and isinstance(cwd, str) and cwd:
                sciezka = os.path.join(cwd, sciezka)
            return wiadomosc_do_sprawdzenia(os.path.normpath(sciezka), czytaj)
        raise Odmowa(f"{POSTAC} {PONOW}")
    reszta = slowa[len(PRZEDROSTEK_SUDO):] if slowa[:len(PRZEDROSTEK_SUDO)] == PRZEDROSTEK_SUDO else slowa
    if reszta and os.path.basename(reszta[0]) == START:
        if len(reszta) == 1:
            return BEZ_LINII
        if len(reszta) == 2 and ID_WIADOMOSCI.match(reszta[1]):
            return wiadomosc_do_sprawdzenia(os.path.join(skrzynka, reszta[1] + ".json"), czytaj)
    raise Odmowa(f"{POSTAC} {PONOW}")


def tekst_tresci(tresc):
    """Tekst treści wiadomości: napis albo złączone bloki text."""
    if isinstance(tresc, str):
        return tresc
    if isinstance(tresc, list):
        return "\n".join(b.get("text", "") for b in tresc
                         if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str))
    return ""


def od_czlowieka(linia, tresc):
    """Czy linia type user to wiadomość człowieka: wykluczenie znanych rodzajów nie-człowieka (jak w
    pokazanie-szkicu.py); nieznane pochodzenie, np. Remote Control, liczy się jako człowiek."""
    if linia.get("isMeta") or linia.get("isCompactSummary") or "toolUseResult" in linia:
        return False
    if isinstance(tresc, list) and any(isinstance(b, dict) and b.get("type") == "tool_result" for b in tresc):
        return False
    origin = linia.get("origin")
    if linia.get("turnOrigin") in NIE_CZLOWIEK or (isinstance(origin, dict) and origin.get("kind") in NIE_CZLOWIEK):
        return False
    return not tekst_tresci(tresc).lstrip().startswith(ZNACZNIK_POWIADOMIENIA)


def odpowiedzi_okienka(linia, tresc, pytania, zapas=False):
    """Odpowiedzi człowieka z wyniku AskUserQuestion w linii zapisu (pusta lista dla innej linii): wartości
    toolUseResult.answers (słownik tekstów) linii z wynikiem bez błędu, którego tool_use_id jest w `pytania`. Z
    `zapas` (dziennik decyzji) bez takich wartości tekst wyniku narzędzia; bez `zapas` (hak) inna postać nie jest
    człowiekiem, bo tekst wyniku ma też pytanie Maestro."""
    if not isinstance(tresc, list):
        return []
    bloki = [b for b in tresc if isinstance(b, dict) and b.get("type") == "tool_result"
             and b.get("tool_use_id") in pytania and b.get("is_error") is not True]
    if not bloki:
        return []
    wynik = linia.get("toolUseResult")
    odpowiedzi = wynik.get("answers") if isinstance(wynik, dict) else None
    if isinstance(odpowiedzi, dict) and odpowiedzi and all(isinstance(o, str) for o in odpowiedzi.values()):
        return list(dict.fromkeys(odpowiedzi.values()))
    if not zapas:
        return []
    teksty = []
    for blok in bloki:
        zawartosc = blok.get("content")
        tekst = zawartosc if isinstance(zawartosc, str) else tekst_tresci(zawartosc)
        teksty.extend(PARA_ODPOWIEDZI.findall(tekst) or [tekst])
    return list(dict.fromkeys(t for t in teksty if t))


def upowaznienie_z_linii(linia):
    """("brak",), ("lista", [ID], termin z strefą, zbiór rodzajów) albo ("zla", linia) dla linii upoważnienia z
    tekstu Maestro; None dla linii w postaci wysyłki, którą Maestro tylko powtarza. Linia bez końcówki `rodzaje:` ma
    pusty zbiór rodzajów, a linia z nieznanym rodzajem jest zła."""
    if linia == BRAK:
        return ("brak",)
    if WZOR_WYSYLKI.match(linia):
        return None
    dopasowanie = WZOR_UPOWAZNIENIA.match(linia)
    if not dopasowanie:
        return ("zla", linia)
    rodzaje = frozenset((dopasowanie.group("rodzaje") or "").split(", ")) - {""}
    if not rodzaje <= set(RODZAJE):
        return ("zla", linia)
    try:
        strefa = zoneinfo.ZoneInfo(dopasowanie.group("strefa"))
        termin = datetime.datetime.strptime(dopasowanie.group("termin"), "%Y-%m-%d %H:%M").replace(tzinfo=strefa)
    except (zoneinfo.ZoneInfoNotFoundError, ValueError, OSError):
        return ("zla", linia)
    return ("lista", dopasowanie.group("idy").split(", "), termin, rodzaje)


def zdarzenia(sciezka, biezace_id):
    """Zdarzenia zapisu rozmowy po kolei, do bieżącego wywołania, bez wywołań z boku: ("upowaznienie", wynik
    upowaznienie_z_linii), ("pytanie",) przy wywołaniu AskUserQuestion i ("czlowiek", tekst) dla wiadomości
    człowieka i każdej odpowiedzi z okienka pytań (odpowiedzi_okienka bez zapasu). Zapis, którego nie da się
    odczytać: odmowa."""
    try:
        plik = open(sciezka, encoding="utf-8", errors="replace")
    except OSError as blad:
        raise Odmowa(f"{WARUNEK}: nie mogę otworzyć zapisu rozmowy ({blad}). {CZEKA}") from blad
    wynik, poprawne, pytania = [], 0, set()
    with plik:
        try:
            for surowa in plik:
                try:
                    linia = json.loads(surowa)
                except ValueError:
                    continue
                if not isinstance(linia, dict):
                    continue
                poprawne += 1
                if linia.get("isSidechain") is True:
                    continue
                wiadomosc = linia.get("message")
                tresc = wiadomosc.get("content") if isinstance(wiadomosc, dict) else None
                if linia.get("type") == "assistant" and isinstance(tresc, list):
                    biezace = False
                    for blok in tresc:
                        if not isinstance(blok, dict):
                            continue
                        if blok.get("type") == "text" and isinstance(blok.get("text"), str):
                            for znacznik in linie_znacznika(blok["text"]):
                                upowaznienie = upowaznienie_z_linii(znacznik)
                                if upowaznienie is not None:
                                    wynik.append(("upowaznienie", upowaznienie))
                        elif blok.get("type") == "tool_use" and biezace_id is not None \
                                and blok.get("id") == biezace_id:
                            biezace = True
                            break
                        elif blok.get("type") == "tool_use" and blok.get("name") == PYTANIE \
                                and isinstance(blok.get("id"), str):
                            pytania.add(blok["id"])
                            wynik.append(("pytanie",))
                        elif blok.get("type") == "tool_use" and do_factory(blok.get("name"), blok.get("input")):
                            wynik.append(("wysylka",))
                    if biezace:
                        break
                elif linia.get("type") == "user" and od_czlowieka(linia, tresc):
                    wynik.append(("czlowiek", tekst_tresci(tresc)))
                elif linia.get("type") == "user":
                    wynik.extend(("czlowiek", odpowiedz) for odpowiedz in odpowiedzi_okienka(linia, tresc, pytania))
        except OSError as blad:
            raise Odmowa(f"{WARUNEK}: błąd odczytu zapisu rozmowy ({blad}). {CZEKA}") from blad
    if poprawne == 0:
        raise Odmowa(f"{WARUNEK}: zapis rozmowy nie ma żadnej poprawnej linii. {CZEKA}")
    return wynik


def splaszcz(tekst):
    return " ".join(tekst.split())


def do_factory(nazwa, wejscie):
    """Czy wywołanie narzędzia w zapisie rozmowy uruchamia wyslij.sh albo start-factory.sh (granica słów zgody)."""
    polecenie = wejscie.get("command") if isinstance(wejscie, dict) else None
    return nazwa in ("Monitor", "Bash") and isinstance(polecenie, str) and (WYSLIJ in polecenie or START in polecenie)


def cudzyslow(znak):
    return znak in "\"'「」『』" or "QUOTATION MARK" in unicodedata.name(znak, "")


def bez_cudzyslowu(slowa):
    """Słowa bez jednej pary znaków cudzysłowu na brzegach: umowa każe podać słowa człowieka w dowolnym
    cudzysłowie, a porównanie z wiadomością człowieka idzie bez niego."""
    if len(slowa) >= 2 and cudzyslow(slowa[0]) and cudzyslow(slowa[-1]):
        return slowa[1:-1].strip()
    return slowa


def sprawdz(linie_wysylki, sciezka_zapisu, biezace_id, teraz):
    """None, gdy każda linia wysyłki ma ważne, potwierdzone upoważnienie; inaczej powód odmowy."""
    wysylki = []
    for linia in linie_wysylki:
        dopasowanie = WZOR_WYSYLKI.match(linia)
        if not dopasowanie:
            return (f"{WARUNEK}: linia wysyłki {linia!r} nie ma postaci `upoważnienie: <ID> [<rodzaj>[,<rodzaj>]] "
                    f"„<cytat>”` (ID jak S-91 albo start:<folder>, rodzaj z: {', '.join(RODZAJE)}). {CZEKA}")
        rodzaje = (dopasowanie.group("rodzaje") or "").split(",")
        wysylki.append((dopasowanie.group("id"), [r for r in rodzaje if r], dopasowanie.group("cytat")))
    if not isinstance(sciezka_zapisu, str) or not sciezka_zapisu:
        return f"{WARUNEK}: wejście haka nie ma zapisu rozmowy (transcript_path). {CZEKA}"
    wynik = zdarzenia(sciezka_zapisu, biezace_id)
    ostatnie = max((i for i, z in enumerate(wynik) if z[0] == "upowaznienie"), default=None)
    if ostatnie is None:
        return (f"{WARUNEK}: w twoich wiadomościach nie ma linii `upoważnienie: <ID>, <ID> do <RRRR-MM-DD GG:MM> "
                f"<strefa IANA>`, którą potwierdził człowiek. {CZEKA}")
    upowaznienie = wynik[ostatnie][1]
    if upowaznienie[0] == "brak":
        return f"{WARUNEK}: ostatnia linia upoważnienia to `{BRAK}`. {CZEKA}"
    if upowaznienie[0] == "zla":
        return (f"{WARUNEK}: ostatnia linia upoważnienia {upowaznienie[1]!r} nie ma postaci `upoważnienie: <ID>, <ID> "
                f"do <RRRR-MM-DD GG:MM> <strefa IANA>[ rodzaje: <rodzaj>, <rodzaj>]` ze znaną strefą i rodzajami z: "
                f"{', '.join(RODZAJE)}. {CZEKA}")
    if not any(z[0] == "czlowiek" for z in wynik[ostatnie + 1:]):
        return (f"{WARUNEK}: po ostatniej linii upoważnienia nie ma wiadomości człowieka, która je potwierdza. "
                f"{CZEKA}")
    _, lista, termin, rodzaje_linii = upowaznienie
    if teraz >= termin:
        return f"{WARUNEK}: termin upoważnienia {termin.isoformat()} minął. {CZEKA}"
    slowa_czlowieka = [splaszcz(z[1]) for z in wynik if z[0] == "czlowiek"]
    for id_wysylki, rodzaje, cytat in wysylki:
        if id_wysylki not in lista:
            return f"{WARUNEK}: {id_wysylki} nie jest na liście upoważnienia ({', '.join(lista)}). {CZEKA}"
        for rodzaj in rodzaje:
            if rodzaj not in rodzaje_linii:
                nazwane = ", ".join(r for r in RODZAJE if r in rodzaje_linii) or "żadnego"
                return (f"{WARUNEK}: rodzaju {rodzaj} nie ma w potwierdzonej linii upoważnienia (rodzaje: {nazwane}). "
                        f"{CZEKA}")
        if not any(splaszcz(cytat) in tekst for tekst in slowa_czlowieka):
            return f"{WARUNEK}: cytat „{cytat}” nie jest fragmentem wiadomości człowieka w rozmowie. {CZEKA}"
    return None


def sprawdz_wybory(linie_wyboru, sciezka_zapisu, biezace_id):
    """None, gdy słowa każdej linii `wybór: <klucz> · <słowa>` (bez jednej pary cudzysłowu na brzegach) są
    fragmentem wiadomości człowieka (wpisanej albo z okienka pytań) od pierwszego z ostatnich wywołań
    AskUserQuestion, między którymi nie było wysyłki do Factory, do bieżącego wywołania; inaczej powód odmowy."""
    slowa = []
    for linia in linie_wyboru:
        dopasowanie = WZOR_WYBORU.match(linia)
        if not dopasowanie:
            return (f"{WARUNEK_WYBORU}: linia {linia!r} nie ma postaci `wybór: <klucz> · <słowa człowieka>`. "
                    f"{CZEKA_WYBOR}")
        slowa.append(bez_cudzyslowu(dopasowanie.group("slowa").strip()))
    if not isinstance(sciezka_zapisu, str) or not sciezka_zapisu:
        return f"{WARUNEK_WYBORU}: wejście haka nie ma zapisu rozmowy (transcript_path). {CZEKA_WYBOR}"
    wynik = zdarzenia(sciezka_zapisu, biezace_id)
    ostatnie = max((i for i, z in enumerate(wynik) if z[0] == "pytanie"), default=None)
    if ostatnie is None:
        return (f"{WARUNEK_WYBORU}: w rozmowie nie ma pytania okienkiem pytań (AskUserQuestion), więc słowa po "
                f"`wybór:` nie są odpowiedzią człowieka. {CZEKA_WYBOR}")
    # Pytania jednej wiadomości Factory idą kilkoma wywołaniami okienka jedno po drugim (umowa, „Rozmowa z sesją
    # główną”), więc granica cofa się do pierwszego z nich; wysyłka do Factory zamyka starsze odpowiedzi.
    for i in range(ostatnie - 1, -1, -1):
        if wynik[i][0] == "wysylka":
            break
        if wynik[i][0] == "pytanie":
            ostatnie = i
    teksty = [splaszcz(z[1]) for z in wynik[ostatnie + 1:] if z[0] == "czlowiek"]
    for slowo in slowa:
        if not any(splaszcz(slowo) in tekst for tekst in teksty):
            return (f"{WARUNEK_WYBORU}: słowa „{slowo}” nie są fragmentem wiadomości człowieka po ostatnim pytaniu "
                    f"okienkiem pytań; własna odpowiedź Maestro ani słowa ze starszej odpowiedzi nie są zgodą. "
                    f"{CZEKA_WYBOR}")
    return None


def ocen(wejscie, teraz=None, czytaj=czytaj_plik, skrzynka=SKRZYNKA):
    """None, gdy wywołanie przechodzi; inaczej powód odmowy. teraz: chwila ze strefą (domyślnie zegar)."""
    if not isinstance(wejscie, dict):
        return None
    try:
        linie, wybory = wysylka(wejscie.get("tool_name"), wejscie.get("tool_input"), wejscie.get("cwd"), czytaj,
                                skrzynka)
        if not linie:
            if not wybory:
                return None
            return sprawdz_wybory(wybory, wejscie.get("transcript_path"), wejscie.get("tool_use_id"))
        if len(wybory) > len(linie):
            return (f"{WARUNEK}: wiadomość ma więcej linii `wybór:` ({len(wybory)}) niż linii `upoważnienie:` "
                    f"({len(linie)}); decyzja z upoważnienia i zgoda człowieka idą osobnymi wiadomościami. {CZEKA}")
        teraz = teraz or datetime.datetime.now(datetime.timezone.utc)
        return sprawdz(linie, wejscie.get("transcript_path"), wejscie.get("tool_use_id"), teraz)
    except Odmowa as odmowa:
        return str(odmowa)
    except Exception as blad:  # noqa: BLE001 — błąd programu przy wysyłce: odmowa (CWE-636)
        return f"{WARUNEK}: błąd programu upoważnienia ({type(blad).__name__}: {blad}). {CZEKA}"


def main():
    try:
        wejscie = json.load(sys.stdin)
    except (ValueError, UnicodeDecodeError) as blad:
        print(f"upowaznienie: wejście haka nie jest JSON: {blad}", file=sys.stderr)
        return 1
    powod = ocen(wejscie)
    if powod is not None:
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                                 "permissionDecisionReason": powod}}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        KOD = main()
    except Exception as BLAD:  # noqa: BLE001 — każdy inny błąd: kod 1, nigdy 2
        print(f"upowaznienie: {type(BLAD).__name__}: {BLAD}", file=sys.stderr)
        KOD = 1
    sys.exit(1 if KOD else 0)
