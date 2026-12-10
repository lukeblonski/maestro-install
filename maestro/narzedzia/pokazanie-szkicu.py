#!/usr/bin/env -S python3 -I
"""Hak PreToolUse konta Maestro w obu trybach: opis zmiany idzie do Factory dopiero po kierunku potwierdzonym przez
człowieka i po niezależnym agencie z samym problemem, z częściami wzoru opisu (zmiana jedna-droga-opisu, K5).

Wysyłka opisu to wywołanie Monitor albo Bash z wyslij.sh <plik> (bez `czekaj`), gdzie plik to wiadomość JSON, której
pole tekst ma wiersz nagłówka tabeli przyczyn (TABELA), do dowolnego folderu, bez względu na pole rozmowa i na początek
`Stan po przerwie:`. Przechodzi (kod 0 bez wyjścia) tylko, gdy wszystkie warunki są prawdą:
  - tekst wiadomości ma część Problem i każdą część wspólną wzoru (CZESCI), każdą na początku linii;
  - po ostatniej wykonanej wysyłce opisu (wywołanie z wynikiem bez błędu: wysyłka odrzucona przez hak, przerwana
    albo bez zgody na narzędzie się nie liczy, więc po niej człowiek nie potwierdza kierunku drugi raz) w zapisie
    rozmowy jest linia kierunku z bloku text wiadomości Maestro, a
    ostatnia taka linia nie jest `kierunek: brak` (wynik narzędzia, wejście narzędzia i wiadomość człowieka się nie
    liczą);
  - po tej linii jest wiadomość człowieka (zdarzenie Monitora, raport agenta, wynik narzędzia, wstawki systemu i
    zadanie z harmonogramu nie są wiadomością człowieka; nieznane pochodzenie, np. Remote Control, jest);
  - po tej wiadomości jest wywołanie Agent z wynikiem bez błędu, którego prompt nie ma wiersza nagłówka tabeli
    przyczyn ani linii z nazwą części wzoru (agent z samym problemem).
Linia kierunku to każda linia, która po spacjach i znakach nagłówka, listy, cytatu albo pogrubienia zaczyna się od
słowa `kierunek` z dwukropkiem, w każdej wielkości liter. Czytanie zapisu kończy się na bieżącym wywołaniu, a linie
agentów z boku się nie liczą. Inaczej odmowa (permissionDecision deny) z powodem, który nazywa niespełniony warunek.
Odmowę dostaje też nieczytelny zapis rozmowy, brak transcript_path i każdy błąd programu przy wysyłce opisu: kontrola,
która nie umie ocenić wysyłki, odmawia.

Każde inne wywołanie (Agent, wiadomość bez wiersza nagłówka tabeli, `wyslij.sh czekaj`, plik, którego nie da się
przeczytać, polecenie bez wyslij.sh): kod 0 bez wyjścia i bez czytania zapisu rozmowy. Program nigdy nie kończy się
kodem 2 i nigdy nie zwraca permissionDecision allow. Polecenie z wejścia haka jest tylko dzielone na słowa, nigdy nie
trafia do powłoki; pliki są tylko czytane.
"""

import json
import os
import re
import shlex
import sys

NARZEDZIE = "wyslij.sh"
# Kopia stałych ze skills/impl-review/references/znaczniki.json (czesci_wzoru, kolumny_przyczyn, linia_kierunku): hak
# nie czyta plików Factory, a scripts/test_instalator.py porównuje kopię z oryginałem.
CZESCI = ("Przykład", "Po co w strategii", "Czego nie zbuduję", "Czego nie wiem", "Granice")
KOLUMNY_TABELI = ("Problem", "Przyczyna", "Dowód", "Czym załatwiona")
KIERUNEK = "kierunek:"
PROBLEM = "Problem"
TABELA = "| " + " | ".join(KOLUMNY_TABELI) + " |"
POWOD = "opis idzie do Factory dopiero po kierunku, odpowiedzi człowieka i agencie"
# Wywołanie, którego odmówił ten hak albo hak upoważnienia (narzedzia/upowaznienie.py, zmiana upowaznienie-na-noc), nie
# jest wysyłką: stałe fragmenty ich powodów odmowy (hak nie czyta tamtego programu, więc ma własną kopię).
POWODY_ODMOWY = (POWOD, "program upoważnienia", "Zatrzymane: decyzja z upoważnienia")
RODZAJ_OPIS = "opis"
DROGA = ("Napisz kierunek w 1–2 zdaniach z linią `kierunek: …`, poczekaj na odpowiedź człowieka, daj opis agentowi z "
         "samym problemem (słowa człowieka, dowody i ścieżka pliku opisu) i dopiero potem wyślij opis; nie wysyłaj go "
         "inną drogą.")
# Pochodzenie wiadomości, która nie jest od człowieka (zdarzenie Monitora, raport agenta, agent, zadanie z harmonogramu).
NIE_CZLOWIEK = {"task-notification", "task_notification", "peer", "scheduled"}
ZNACZNIK_POWIADOMIENIA = "<task-notification>"
# Początek linii przed znacznikiem: spacje i znaki nagłówka, listy, cytatu albo pogrubienia.
POCZATEK = r"^[ \t>#*_\-]*"
# Nazwa części na początku linii, po niej kropka, dwukropek albo koniec linii (np. **Granice.**, ## Granice, - Granice:).
KONIEC_ETYKIETY = r"(?=[*_ \t]*(?:[.:]|$))"
WZORY_CZESCI = tuple(re.compile(POCZATEK + re.escape(c) + KONIEC_ETYKIETY, re.MULTILINE) for c in CZESCI)
WZOR_PROBLEMU = re.compile(POCZATEK + re.escape(PROBLEM) + KONIEC_ETYKIETY, re.MULTILINE)
# Wiersz nagłówka tabeli przyczyn, z dowolnymi spacjami wokół kolumn.
WZOR_TABELI = re.compile(r"^[ \t>]*\|" + r"\|".join(r"[ \t]*" + re.escape(k) + r"[ \t]*" for k in KOLUMNY_TABELI)
                         + r"\|[ \t]*$", re.MULTILINE)
WZOR_KIERUNKU = re.compile(POCZATEK + re.escape(KIERUNEK[:-1]) + r"[*_]*[ \t]*:(?P<reszta>.*)$", re.IGNORECASE)


class NieczytelnyZapis(Exception):
    """Zapisu rozmowy nie da się odczytać."""


def tekst_wiadomosci(tekst):
    """Pole tekst wiadomości JSON albo None."""
    try:
        dane = json.loads(tekst)
    except (ValueError, TypeError):
        return None
    tresc = dane.get("tekst") if isinstance(dane, dict) else None
    return tresc if isinstance(tresc, str) else None


def ma_tabele(tekst):
    """Czy tekst ma wiersz nagłówka tabeli przyczyn."""
    return isinstance(tekst, str) and bool(WZOR_TABELI.search(tekst))


def brakujace_czesci(tekst):
    """Nazwy części opisu (Problem i CZESCI), których tekst nie ma na początku linii, po kolei."""
    braki = [] if WZOR_PROBLEMU.search(tekst) else [PROBLEM]
    return braki + [c for c, wzor in zip(CZESCI, WZORY_CZESCI) if not wzor.search(tekst)]


def prompt_z_opisem(prompt):
    """Czy prompt agenta ma wiersz nagłówka tabeli przyczyn albo linię z nazwą części wzoru."""
    return not isinstance(prompt, str) or ma_tabele(prompt) or any(w.search(prompt) for w in WZORY_CZESCI)


def pliki_wyslania(polecenie, cwd):
    """Ścieżki plików z argumentu wyslij.sh w poleceniu (bez `czekaj`), podzielonym na słowa bez powłoki."""
    if not isinstance(polecenie, str) or NARZEDZIE not in polecenie:
        return []
    try:
        slowa = shlex.split(polecenie)
    except ValueError:
        slowa = polecenie.split()
    sciezki = []
    for i, slowo in enumerate(slowa[:-1]):
        if os.path.basename(slowo) != NARZEDZIE:
            continue
        argument = slowa[i + 1]
        if argument == "czekaj":
            continue
        if not os.path.isabs(argument) and isinstance(cwd, str) and cwd:
            argument = os.path.join(cwd, argument)
        sciezki.append(os.path.normpath(argument))
    return sciezki


def czytaj_plik(sciezka):
    try:
        with open(sciezka, encoding="utf-8") as plik:
            return plik.read()
    except (OSError, UnicodeDecodeError):
        return None


def rodzaj_wywolania(nazwa, wejscie, cwd, tresc_pliku):
    """(RODZAJ_OPIS, tekst wiadomości) dla wysyłki opisu, inaczej None; tresc_pliku(sciezka) daje treść pliku
    wiadomości albo None."""
    if nazwa not in ("Monitor", "Bash") or not isinstance(wejscie, dict):
        return None
    for sciezka in pliki_wyslania(wejscie.get("command"), cwd):
        tekst = tresc_pliku(sciezka)
        tekst = tekst_wiadomosci(tekst) if tekst is not None else None
        if ma_tabele(tekst):
            return RODZAJ_OPIS, tekst
    return None


def tekst_tresci(tresc):
    """Tekst treści wiadomości: napis albo złączone bloki text."""
    if isinstance(tresc, str):
        return tresc
    if isinstance(tresc, list):
        return "\n".join(b.get("text", "") for b in tresc
                         if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str))
    return ""


def tekst_wyniku(blok):
    tresc = blok.get("content")
    if isinstance(tresc, list):
        return "\n".join(b.get("text", "") for b in tresc if isinstance(b, dict) and isinstance(b.get("text"), str))
    return tresc if isinstance(tresc, str) else ""


def od_czlowieka(linia, tresc):
    """Czy linia type user to wiadomość człowieka: wykluczenie znanych rodzajów nie-człowieka."""
    if linia.get("isMeta") or linia.get("isCompactSummary") or "toolUseResult" in linia:
        return False
    if isinstance(tresc, list) and any(isinstance(b, dict) and b.get("type") == "tool_result" for b in tresc):
        return False
    origin = linia.get("origin")
    if linia.get("turnOrigin") in NIE_CZLOWIEK or (isinstance(origin, dict) and origin.get("kind") in NIE_CZLOWIEK):
        return False
    return not tekst_tresci(tresc).lstrip().startswith(ZNACZNIK_POWIADOMIENIA)


def kierunki(tekst):
    """Dla każdej linii kierunku w tekście: True, gdy to `kierunek: brak` albo linia bez treści, inaczej False."""
    wynik = []
    for linia in tekst.splitlines():
        dopasowanie = WZOR_KIERUNKU.match(linia)
        if dopasowanie:
            reszta = dopasowanie.group("reszta").strip(" \t*_.")
            wynik.append(reszta == "" or reszta.casefold() == "brak")
    return wynik


def zdarzenia(sciezka, biezace_id, cwd):
    """Zdarzenia zapisu rozmowy po kolei, do bieżącego wywołania, bez linii agentów z boku: ("kierunek", brak),
    ("czlowiek",), ("agent", id, prompt z opisem) i ("wysylka", id); zbiór id wywołań z wynikiem z powodem odmowy tego
    programu albo haka upoważnienia i zbiór id wywołań z wynikiem bez błędu. Zapis nieczytelny: NieczytelnyZapis."""
    try:
        plik = open(sciezka, encoding="utf-8", errors="replace")
    except OSError as blad:
        raise NieczytelnyZapis(f"nie mogę otworzyć {sciezka}: {blad}") from blad
    wynik, odmowione, udane, zapisane = [], set(), set(), {}
    poprawne = 0
    biezace = False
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
                katalog = linia.get("cwd") if isinstance(linia.get("cwd"), str) else cwd
                if linia.get("type") == "assistant" and isinstance(tresc, list):
                    for blok in tresc:
                        if not isinstance(blok, dict):
                            continue
                        if blok.get("type") == "text" and isinstance(blok.get("text"), str):
                            wynik.extend(("kierunek", brak) for brak in kierunki(blok["text"]))
                        elif blok.get("type") == "tool_use":
                            nazwa, wejscie, uid = blok.get("name"), blok.get("input"), blok.get("id")
                            if uid is not None and uid == biezace_id:
                                biezace = True
                                break
                            if nazwa == "Write" and isinstance(wejscie, dict) \
                                    and isinstance(wejscie.get("file_path"), str) \
                                    and isinstance(wejscie.get("content"), str):
                                zapisane[os.path.normpath(wejscie["file_path"])] = wejscie["content"]
                            elif nazwa == "Agent" and isinstance(wejscie, dict):
                                wynik.append(("agent", uid, prompt_z_opisem(wejscie.get("prompt"))))
                            elif rodzaj_wywolania(nazwa, wejscie, katalog, zapisane.get) is not None:
                                wynik.append(("wysylka", uid))
                elif linia.get("type") == "user":
                    if isinstance(tresc, list):
                        for blok in tresc:
                            if not isinstance(blok, dict) or blok.get("type") != "tool_result":
                                continue
                            if any(powod in tekst_wyniku(blok) for powod in POWODY_ODMOWY):
                                odmowione.add(blok.get("tool_use_id"))
                            elif blok.get("is_error") is not True:
                                udane.add(blok.get("tool_use_id"))
                    if od_czlowieka(linia, tresc):
                        wynik.append(("czlowiek",))
                if biezace:
                    break
        except OSError as blad:
            raise NieczytelnyZapis(f"błąd odczytu {sciezka}: {blad}") from blad
    if poprawne == 0:
        raise NieczytelnyZapis(f"{sciezka} nie ma żadnej poprawnej linii JSON")
    return wynik, odmowione, udane


def pokazano(sciezka, biezace_id, cwd):
    """None, gdy po ostatniej wykonanej wysyłce opisu (z wynikiem bez błędu) jest ostatnia linia kierunku (nie `brak`), po niej
    wiadomość człowieka, a po niej agent z samym problemem z wynikiem bez błędu; inaczej brakujący warunek."""
    wynik, odmowione, udane = zdarzenia(sciezka, biezace_id, cwd)
    start = 0
    for i, zdarzenie in enumerate(wynik):
        if zdarzenie[0] == "wysylka" and zdarzenie[1] not in odmowione and zdarzenie[1] in udane:
            start = i + 1
    po = wynik[start:]
    linie = [i for i, z in enumerate(po) if z[0] == "kierunek"]
    if not linie:
        return f"od poprzedniej wysyłki opisu w twoich wiadomościach nie ma linii `{KIERUNEK} …`"
    if po[linie[-1]][1]:
        return f"ostatnia linia kierunku to `{KIERUNEK} brak` albo linia bez kierunku"
    ludzie = [i for i in range(linie[-1] + 1, len(po)) if po[i][0] == "czlowiek"]
    if not ludzie:
        return f"po ostatniej linii `{KIERUNEK} …` nie ma wiadomości człowieka, która ją potwierdza"
    agenci = [z for z in po[ludzie[0] + 1:] if z[0] == "agent" and z[1] in udane]
    if any(not z[2] for z in agenci):
        return None
    if agenci:
        return ("agent po odpowiedzi człowieka dostał w prompcie opis (wiersz nagłówka tabeli przyczyn albo linię z "
                "nazwą części wzoru), a nie sam problem")
    return "po odpowiedzi człowieka na kierunek nie ma agenta, który sprawdził opis"


def ocen(wejscie, czytaj=czytaj_plik):
    """None, gdy wywołanie przechodzi; inaczej powód odmowy."""
    if not isinstance(wejscie, dict):
        return None
    cwd = wejscie.get("cwd")
    wysylka = rodzaj_wywolania(wejscie.get("tool_name"), wejscie.get("tool_input"), cwd, czytaj)
    if wysylka is None:
        return None
    try:
        braki = brakujace_czesci(wysylka[1])
        if braki:
            return (f"Zatrzymane: {POWOD}. Opis nie ma części {', '.join(braki)} na początku linii (wzór: część "
                    f"{PROBLEM} z tabelą przyczyn {TABELA} i części {', '.join(CZESCI)}). Uzupełnij opis według "
                    "skilla opis-zmiany. " + DROGA)
        sciezka = wejscie.get("transcript_path")
        if not isinstance(sciezka, str) or not sciezka:
            raise NieczytelnyZapis("wejście haka nie ma transcript_path")
        brak = pokazano(sciezka, wejscie.get("tool_use_id"), cwd)
        return None if brak is None else f"Zatrzymane: {POWOD}: {brak}. {DROGA}"
    except NieczytelnyZapis as blad:
        return (f"Zatrzymane: {POWOD}: program nie odczytał zapisu rozmowy ({blad}), więc nie sprawdzi kierunku i "
                f"agenta. {DROGA}")
    except Exception as blad:  # noqa: BLE001 — błąd programu przy wysyłce opisu: odmowa (K5)
        return f"Zatrzymane: {POWOD}: błąd programu ({type(blad).__name__}: {blad}). {DROGA}"


def main():
    try:
        wejscie = json.load(sys.stdin)
    except (ValueError, UnicodeDecodeError) as blad:
        print(f"pokazanie-szkicu: wejście haka nie jest JSON: {blad}", file=sys.stderr)
        return 1
    if not isinstance(wejscie, dict):
        print("pokazanie-szkicu: wejście haka nie jest obiektem JSON", file=sys.stderr)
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
        print(f"pokazanie-szkicu: {type(BLAD).__name__}: {BLAD}", file=sys.stderr)
        KOD = 1
    sys.exit(1 if KOD else 0)
