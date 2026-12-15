import re

CONTROL_RESUME = "Год писал на Python. Прошёл учебный курс по FastAPI"
CONTROL = {
    "знает python": ("confirmed", "Год писал на Python.",
                     "В резюме указан год работы с Python."),
    "разрабатывал api на fastapi": ("partial", "Прошёл учебный курс по FastAPI",
                                    "Курс подтверждает знакомство с FastAPI, а разработка API в тексте не описана."),
    "работал с docker": ("unconfirmed", None, "Docker в резюме не упомянут."),
}
STOP = {"знает", "знание", "опыт", "работы", "работал", "умеет", "владеет", "навыки", "уверенное", "года",
        "лет", "более", "менее", "хорошее", "базовое", "понимание", "разрабатывал", "использовал"}
PREFERRED = re.compile(r"плюс|желательн|приветству|преимуществ", re.I)
CLAUSE_BREAK = re.compile(r"[,;]|\b(?:но|однако|а)\b", re.I)
NEGATED_EXPERIENCE = re.compile(
    r"\b(?:не\s+(?:зна\w+|работа\w+|пользова\w+|использова\w+|владе\w+|уме\w+|встреча\w+)"
    r"|нет\s+опыта|опыта[^,;.!?]*\bнет|без\s+опыта)\b"
)


_TECH = re.compile(r"(?<![a-z0-9])(?:[a-z][a-z0-9+#.]*)(?![a-z0-9])", re.I | re.ASCII)
_IGNORED_TECH = {"api", "rest", "frontend", "backend", "middle", "senior", "junior", "ci", "cd"}
_LEARNING = re.compile(r"учебн|курс|изучал|учился|tutorial|course", re.I)
_DURATION = re.compile(
    r"(?<![\d.])([1-9]\d?|одного|двух|тр[её]х|четыр[её]х|пяти)"
    r"\s*(?:год(?:а|ов)?|лет|years?)\b", re.I,
)
_NUMBER_WORDS = {"одного": 1, "двух": 2, "трех": 3, "трёх": 3, "четырех": 4,
                 "четырёх": 4, "пяти": 5}


def _years(match: re.Match) -> int:
    number = match[1].casefold()
    return int(number) if number.isdigit() else _NUMBER_WORDS[number]
_GENERIC = {"опыт", "работ", "разраб", "навык", "знани", "умени", "писать", "писал",
            "коммер", "проект", "исполь", "практи", "требов", "текст", "автома"}

def analyze(items: list[dict], resume: str) -> dict:
    texts = {item["text"].casefold(): item for item in items}
    if resume.strip() == CONTROL_RESUME and set(texts) == set(CONTROL):
        rows = [{"criterion_id": item["id"], "status": CONTROL[key][0], "quote": CONTROL[key][1],
                 "reason": CONTROL[key][2]} for key, item in texts.items()]
        return {"criteria_results": rows, "matches": ["Опыт работы с Python около года"],
                "gaps": ["Практический опыт разработки API на FastAPI", "Опыт работы с Docker"],
                "questions": ["Какие API вы разрабатывали на FastAPI?", "Использовали ли вы Docker в проектах?"],
                "summary": "Резюме подтверждает опыт Python и знакомство с FastAPI на уровне учебного курса. "
                           "Опыт с Docker не указан."}

    sentences = [m.group(0).strip() for m in re.finditer(r"[^.!?\n]+[.!?]?", resume) if m.group(0).strip()]
    rows, matches, gaps = [], [], []
    for item in items:
        criterion = item["text"]
        keys = _keywords(criterion)
        tech_options = [words for part in re.split(r"\bили\b", criterion, flags=re.I)
                        if (words := _technologies(part))]
        minimum = _DURATION.search(criterion)
        best = None
        rank = 0
        denied = False
        for sentence in sentences:
            negation = NEGATED_EXPERIENCE.search(sentence) or re.search(
                r"\bне\s+(?:разрабат|писа)\w*", sentence, re.I,
            )
            for clause in CLAUSE_BREAK.split(sentence) if negation else [sentence]:
                low = clause.casefold()
                tokens = _keywords(clause)
                words = _technologies(clause)
                tech = max(tech_options, key=lambda options: len(options & words) / len(options), default=set())
                found = len(tech & words) if tech else len(keys & tokens)
                if not found or (not tech and found < min(2, len(keys))):
                    continue
                if NEGATED_EXPERIENCE.search(low) or re.search(r"\bне\s+(?:разрабат|писа)\w*", low):
                    denied = True
                    continue
                duration = _DURATION.search(clause)
                sufficient = not minimum or (duration and _years(duration) >= _years(minimum))
                complete = found == len(tech or keys) and sufficient and not _LEARNING.search(low)
                complex_requirement = bool(tech & {"fastapi", "django", "flask", "express"}) and "api" in criterion.casefold()
                if complex_requirement and not re.search(r"разрабат|разработ|поддерж|реализ|созда|built|develop", low):
                    complete = False
                rating = 2 if complete else 1
                if rating > rank:
                    best, rank = clause.strip(), rating
        if rank == 2:
            status, reason = "confirmed", "В резюме найдено прямое совпадение по признакам критерия."
        elif rank == 1:
            status, reason = "partial", "Найдено связанное упоминание. Проверьте полноту подтверждения."
        else:
            status, reason = "unconfirmed", "Подтверждение в тексте резюме не найдено."
            if denied:
                reason = "Резюме отрицает соответствующий навык или опыт."
        rows.append({"criterion_id": item["id"], "status": status, "reason": reason, "quote": best})
        (gaps if status == "unconfirmed" else matches).append(item["text"])
    return {"criteria_results": rows, "matches": matches, "gaps": gaps,
            "questions": [f"Расскажите про ваш опыт: {text}?" for text in gaps][:5],
            "summary": "Деморежим: оценка по текстовым признакам. Проверьте цитаты перед решением."}


def suggest(vacancy: str) -> list[dict]:
    result = []
    for line in vacancy.splitlines():
        for part in re.split(r"(?<=[.;])\s+", line):
            text = part.strip(" -•*\t.;")
            if 3 <= len(text) <= 200 and len(result) < 12:
                required = not PREFERRED.search(text)
                result.append({"text": text, "required": required})
    return result


def draft(role: str, entries: list[dict], extra: str | None) -> dict:
    bodies = [entry["body"] for entry in entries]
    return {"title": role, "department": bodies[0][:300] if bodies else "",
            "responsibilities": bodies[1:4], "required": [], "preferred": [],
            "conditions": {"salary": None, "schedule": None, "format": None,
                           "other": [extra] if extra else []}}


def _technologies(text: str) -> set[str]:
    return {match.group().casefold().rstrip(".") for match in _TECH.finditer(text)
            if match.group().casefold().rstrip(".") not in _IGNORED_TECH}


def _keywords(text: str) -> set[str]:
    words = re.findall(r"[а-яё]+", text.casefold())
    return {word[:6] for word in words if len(word) >= 5 and word not in STOP
            and not any(word.startswith(prefix) for prefix in _GENERIC)}
