#!/usr/bin/env -S python3 -I
"""Hak PreToolUse konta Maestro w trybie autora: szkic pozycji laboratorium idzie do konsultacji dopiero po
pokazaniu go człowiekowi według wzoru i po odpowiedzi człowieka (zmiana szkic-przed-konsultacja, Z1, Z3-Z5).

Wysyłka szkicu ma dwa rodzaje, liczone osobno:
  factory  Monitor albo Bash z wyslij.sh <plik>, gdzie plik to wiadomość JSON z folderem laboratorium, bez
           niepustego pola rozmowa i z tekstem, który zaczyna się od „sprawdź pozycję” (bez względu na wielkość
           liter; tekst, który tylko wspomina tę frazę, np. zapis zaakceptowanej pozycji, nie jest wysyłką szkicu);
  agent    Agent, którego prompt wskazuje plik z notatki/szkice/ ze wszystkimi nazwami części wzoru; taki plik musi
           mieć też problem i tabelę przyczyn (zmiana co-zbuduje, C19), inaczej odmowa z powodem POWOD.
Wysyłka rodzaju R przechodzi, gdy w zapisie rozmowy po ostatniej nieodmówionej wysyłce rodzaju R jest odpowiedź
Maestro ze wszystkimi nazwami części wzoru, każdą na początku linii (jak nagłówki części szkicu), z częścią Problem na
początku linii i z wierszem nagłówka tabeli przyczyn, a po niej wiadomość człowieka. Czytanie zapisu kończy się na
bieżącym wywołaniu, więc wywołania zapisane po nim się nie liczą. Inaczej odmowa (permissionDecision deny) z powodem
POWOD. Zdarzenie Monitora, raport agenta, wynik narzędzia i wstawki systemu nie są wiadomością człowieka.

Każde inne wywołanie: kod 0 bez wyjścia i bez czytania zapisu rozmowy. Zapis, którego nie da się odczytać, i każdy
nieoczekiwany błąd przy wysyłce szkicu: przepuszczenie z komunikatem dla Maestro (additionalContext, bez decyzji).
Program nigdy nie kończy się kodem 2 i nigdy nie zwraca permissionDecision allow. Polecenie z wejścia haka jest
tylko dzielone na słowa, nigdy nie trafia do powłoki; plik wiadomości jest tylko czytany.
"""

import json
import os
import re
import shlex
import sys

LAB = "/home/factory/fabryka"
SZKICE = "notatki/szkice/"
NARZEDZIE = "wyslij.sh"
FRAZA = "sprawdź pozycję"
# Części wzoru opisu pozycji laboratorium (skills/intent/references/co-zbuduje.md, „One pattern”): czesci_wzoru z
# czesci_wzoru_laboratorium po Przykładzie (znaczniki.json); hak nie czyta plików Factory, więc ma własną kopię.
CZESCI = ("Przykład", "Pod spodem", "Co się zmieni", "Po co w strategii", "Czego nie zbuduję", "Czego nie wiem",
          "Granice")
POWOD = "pokaż szkic według wzoru i poczekaj na odpowiedź"
# Wywołanie, którego odmówił hak upoważnienia (narzedzia/upowaznienie.py, zmiana upowaznienie-na-noc), też nie jest
# wysyłką: stałe fragmenty jego powodów odmowy (hak nie czyta tamtego programu, więc ma własną kopię).
POWODY_ODMOWY = (POWOD, "program upoważnienia", "Zatrzymane: decyzja z upoważnienia")
# Zmiana co-zbuduje (C19): szkic zaczyna się od problemu i tabeli przyczyn (wzór skills/intent/references/intent-block.md).
PROBLEM = "Problem"
KOLUMNY_TABELI = ("Problem", "Przyczyna", "Dowód", "Czym załatwiona")
TABELA = "| " + " | ".join(KOLUMNY_TABELI) + " |"
RODZAJ_FACTORY = "factory"
RODZAJ_AGENT = "agent"
OPIS_RODZAJU = {
    RODZAJ_FACTORY: "Nowa rozmowa „sprawdź pozycję” do laboratorium",
    RODZAJ_AGENT: "Agent na pliku szkicu z notatki/szkice/",
}
# Pochodzenie wiadomości, która nie jest od człowieka (zdarzenie Monitora, raport agenta, agent, zadanie z harmonogramu).
NIE_CZLOWIEK = {"task-notification", "task_notification", "peer", "scheduled"}
ZNACZNIK_POWIADOMIENIA = "<task-notification>"
# Nazwa części na początku linii, po znakach nagłówka, listy, cytatu albo pogrubienia.
WZORY_CZESCI = tuple(re.compile(r"^[ \t>#*_\-]*" + re.escape(c), re.MULTILINE) for c in CZESCI)
WZOR_PROBLEMU = re.compile(r"^[ \t>#*_\-]*" + re.escape(PROBLEM) + r"\b", re.MULTILINE)
# Wiersz nagłówka tabeli przyczyn, z dowolnymi spacjami wokół kolumn.
WZOR_TABELI = re.compile(r"^[ \t>]*\|" + r"\|".join(r"[ \t]*" + re.escape(k) + r"[ \t]*" for k in KOLUMNY_TABELI)
                         + r"\|[ \t]*$", re.MULTILINE)
# Ścieżka z notatki/szkice/ w poleceniu agenta, bez otaczających cudzysłowów, nawiasów i znaków przestankowych.
SCIEZKA_SZKICU = re.compile(r"[^\s`'\"<>()\[\]{},;]*" + re.escape(SZKICE) + r"[^\s`'\"<>()\[\]{},;]*")


class NieczytelnyZapis(Exception):
    """Zapisu rozmowy nie da się odczytać."""


def wiadomosc_factory(tekst):
    """Czy tekst JSON to nowa rozmowa „sprawdź pozycję” do laboratorium."""
    try:
        dane = json.loads(tekst)
    except (ValueError, TypeError):
        return False
    if not isinstance(dane, dict):
        return False
    folder, tresc = dane.get("folder"), dane.get("tekst")
    if not isinstance(folder, str) or not folder or os.path.normpath(folder) != os.path.normpath(LAB):
        return False
    if dane.get("rozmowa"):
        return False
    return isinstance(tresc, str) and tresc.casefold().lstrip().startswith(FRAZA)


def ma_czesci(tekst):
    """Czy tekst ma wszystkie nazwy części wzoru, każdą na początku linii."""
    return isinstance(tekst, str) and all(wzor.search(tekst) for wzor in WZORY_CZESCI)


def ma_tabele(tekst):
    """Czy tekst ma część Problem na początku linii i wiersz nagłówka tabeli przyczyn."""
    return isinstance(tekst, str) and bool(WZOR_PROBLEMU.search(tekst)) and bool(WZOR_TABELI.search(tekst))


def pliki_szkicu(prompt, cwd):
    """Ścieżki plików z notatki/szkice/ wskazanych w poleceniu agenta."""
    sciezki = []
    for slowo in SCIEZKA_SZKICU.findall(prompt):
        slowo = slowo.rstrip(".:!?")
        if not os.path.isabs(slowo) and isinstance(cwd, str) and cwd:
            slowo = os.path.join(cwd, slowo)
        sciezki.append(os.path.normpath(slowo))
    return sciezki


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


def rodzaj_wywolania(nazwa, wejscie, cwd, tresc_pliku, tresc_szkicu=czytaj_plik):
    """RODZAJ_FACTORY, RODZAJ_AGENT albo None; tresc_pliku(sciezka) daje treść wiadomości albo None,
    tresc_szkicu(sciezka) treść pliku szkicu albo None."""
    if not isinstance(wejscie, dict):
        return None
    if nazwa == "Agent":
        prompt = wejscie.get("prompt")
        if not isinstance(prompt, str) or SZKICE not in prompt:
            return None
        return RODZAJ_AGENT if any(ma_czesci(tresc_szkicu(s)) for s in pliki_szkicu(prompt, cwd)) else None
    if nazwa in ("Monitor", "Bash"):
        for sciezka in pliki_wyslania(wejscie.get("command"), cwd):
            tekst = tresc_pliku(sciezka)
            if tekst is not None and wiadomosc_factory(tekst):
                return RODZAJ_FACTORY
    return None


def szkic_bez_tabeli(wejscie, cwd, tresc_szkicu=czytaj_plik):
    """Ścieżka pliku szkicu (ze wszystkimi częściami wzoru) wskazanego agentowi, gdy żaden taki plik nie ma problemu i
    tabeli przyczyn; None, gdy któryś ma albo gdy wywołanie nie wskazuje pliku szkicu."""
    prompt = wejscie.get("prompt") if isinstance(wejscie, dict) else None
    if not isinstance(prompt, str):
        return None
    szkice = [(s, tresc_szkicu(s)) for s in pliki_szkicu(prompt, cwd)]
    szkice = [(s, tekst) for s, tekst in szkice if ma_czesci(tekst)]
    if not szkice or any(ma_tabele(tekst) for _, tekst in szkice):
        return None
    return szkice[0][0]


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


def zdarzenia(sciezka, biezace_id, cwd):
    """Zdarzenia zapisu rozmowy po kolei: ("pokazanie",), ("czlowiek",), ("wysylka", rodzaj, id) i zbiór id wywołań,
    których wynik ma powód odmowy tego programu albo haka upoważnienia."""
    try:
        plik = open(sciezka, encoding="utf-8", errors="replace")
    except OSError as blad:
        raise NieczytelnyZapis(f"nie mogę otworzyć {sciezka}: {blad}") from blad
    wynik, odmowione, teksty, pokazane, zapisane = [], set(), {}, set(), {}
    poprawne = 0
    biezace = False

    def tresc_szkicu(sciezka):
        return zapisane[sciezka] if sciezka in zapisane else czytaj_plik(sciezka)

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
                    klucz = wiadomosc.get("id") or linia.get("uuid") or id(linia)
                    for blok in tresc:
                        if not isinstance(blok, dict):
                            continue
                        if blok.get("type") == "text" and isinstance(blok.get("text"), str):
                            teksty[klucz] = teksty.get(klucz, "") + "\n" + blok["text"]
                            if klucz not in pokazane and ma_czesci(teksty[klucz]) and ma_tabele(teksty[klucz]):
                                pokazane.add(klucz)
                                wynik.append(("pokazanie",))
                        elif blok.get("type") == "tool_use":
                            nazwa, wejscie, uid = blok.get("name"), blok.get("input"), blok.get("id")
                            if nazwa == "Write" and isinstance(wejscie, dict) \
                                    and isinstance(wejscie.get("file_path"), str) \
                                    and isinstance(wejscie.get("content"), str):
                                zapisane[os.path.normpath(wejscie["file_path"])] = wejscie["content"]
                                continue
                            if uid is not None and uid == biezace_id:
                                biezace = True
                                break
                            rodzaj = rodzaj_wywolania(nazwa, wejscie, katalog, zapisane.get, tresc_szkicu)
                            if rodzaj is not None:
                                wynik.append(("wysylka", rodzaj, uid))
                elif linia.get("type") == "user":
                    if isinstance(tresc, list):
                        for blok in tresc:
                            if isinstance(blok, dict) and blok.get("type") == "tool_result" \
                                    and any(powod in tekst_wyniku(blok) for powod in POWODY_ODMOWY):
                                odmowione.add(blok.get("tool_use_id"))
                    if od_czlowieka(linia, tresc):
                        wynik.append(("czlowiek",))
                if biezace:
                    break
        except OSError as blad:
            raise NieczytelnyZapis(f"błąd odczytu {sciezka}: {blad}") from blad
    if poprawne == 0:
        raise NieczytelnyZapis(f"{sciezka} nie ma żadnej poprawnej linii JSON")
    return wynik, odmowione


def pokazano(sciezka, rodzaj, biezace_id, cwd):
    """Czy po ostatniej nieodmówionej wysyłce rodzaju `rodzaj` jest pokazanie, a po nim wiadomość człowieka."""
    wynik, odmowione = zdarzenia(sciezka, biezace_id, cwd)
    start = 0
    for i, zdarzenie in enumerate(wynik):
        if zdarzenie[0] == "wysylka" and zdarzenie[1] == rodzaj and zdarzenie[2] not in odmowione:
            start = i + 1
    jest_pokazanie = False
    for zdarzenie in wynik[start:]:
        if zdarzenie[0] == "pokazanie":
            jest_pokazanie = True
        elif zdarzenie[0] == "czlowiek" and jest_pokazanie:
            return True
    return False


def wypisz(wyjscie):
    print(json.dumps({"hookSpecificOutput": dict({"hookEventName": "PreToolUse"}, **wyjscie)}, ensure_ascii=False))


def odmowa(rodzaj):
    wypisz({"permissionDecision": "deny",
            "permissionDecisionReason": f"Zatrzymane: {POWOD}. {OPIS_RODZAJU[rodzaj]} rusza dopiero wtedy, gdy od "
                                        "poprzedniej takiej wysyłki pokazałeś człowiekowi w rozmowie szkic, który "
                                        f"zaczyna się od części {PROBLEM} i tabeli przyczyn z nagłówkiem {TABELA}, z "
                                        f"częściami wzoru ({', '.join(CZESCI)}), i człowiek odpisał."})


def odmowa_tabeli(sciezka):
    wypisz({"permissionDecision": "deny",
            "permissionDecisionReason": f"Zatrzymane: {POWOD}. Plik szkicu {sciezka} nie ma części {PROBLEM} i "
                                        f"tabeli przyczyn z nagłówkiem {TABELA}. Dopisz je do pliku, pokaż szkic "
                                        "człowiekowi i poczekaj na odpowiedź."})


def bez_sprawdzenia(przyczyna):
    wypisz({"additionalContext": "Program pokazania szkicu nie odczytał zapisu rozmowy "
                                 f"({przyczyna}), więc ta wysyłka szkicu poszła bez sprawdzenia, czy szkic był "
                                 "pokazany człowiekowi. Powiedz to człowiekowi jednym zdaniem."})


def main():
    try:
        wejscie = json.load(sys.stdin)
    except (ValueError, UnicodeDecodeError) as blad:
        print(f"pokazanie-szkicu: wejście haka nie jest JSON: {blad}", file=sys.stderr)
        return 1
    if not isinstance(wejscie, dict):
        print("pokazanie-szkicu: wejście haka nie jest obiektem JSON", file=sys.stderr)
        return 1
    cwd = wejscie.get("cwd")
    rodzaj = rodzaj_wywolania(wejscie.get("tool_name"), wejscie.get("tool_input"), cwd, czytaj_plik)
    if rodzaj is None:
        return 0
    if rodzaj == RODZAJ_AGENT:
        bez_tabeli = szkic_bez_tabeli(wejscie.get("tool_input"), cwd)
        if bez_tabeli is not None:
            odmowa_tabeli(bez_tabeli)
            return 0
    try:
        sciezka = wejscie.get("transcript_path")
        if not isinstance(sciezka, str) or not sciezka:
            raise NieczytelnyZapis("wejście haka nie ma transcript_path")
        if pokazano(sciezka, rodzaj, wejscie.get("tool_use_id"), cwd):
            return 0
        odmowa(rodzaj)
    except NieczytelnyZapis as blad:
        bez_sprawdzenia(str(blad))
    except Exception as blad:  # noqa: BLE001 — błąd programu nie blokuje Maestro (Z4)
        bez_sprawdzenia(f"błąd programu: {type(blad).__name__}: {blad}")
    return 0


if __name__ == "__main__":
    try:
        KOD = main()
    except Exception as BLAD:  # noqa: BLE001 — każdy inny błąd: kod 1, nigdy 2
        print(f"pokazanie-szkicu: {type(BLAD).__name__}: {BLAD}", file=sys.stderr)
        KOD = 1
    sys.exit(1 if KOD else 0)
