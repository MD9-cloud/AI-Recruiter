import re

from . import config, prompts, stub
from .client import complete_json
from .errors import AIModuleError

MAX_CRITERIA = 15


_HEADER = re.compile(
    r"^(?P<section>описание(?: вакансии| отдела)?|о компании|о проекте|"
    r"обязанности|задачи|обязательные требования|желательные требования|необязательные требования|"
    r"требования(?: к кандидату)?|будет плюсом|преимущества|условия(?: работы)?|мы предлагаем)"
    r"(?:\s*[:—–]\s*|$)",
    re.IGNORECASE,
)
_REQUIREMENTS = {"требования", "требования к кандидату", "обязательные требования",
                 "желательные требования", "необязательные требования", "будет плюсом", "преимущества"}
_OPTIONAL = {"желательные требования", "необязательные требования", "будет плюсом", "преимущества"}
_OPTIONAL_HINT = re.compile(
    r"\b(?:желательн\w*|необязательн\w*|приветству\w*|будет\s+плюсом|будет\s+преимуществом|опциональн\w*)\b",
    re.I,
)
_CRITICAL_HINT = re.compile(r"\b(?:ключев\w*|критич\w*|необходим\w*)\b", re.I)
_SUPPORTING_DUTY = re.compile(
    r"\b(?:участвовать|помогать|документировать|консультировать|сопровождать|поддерживать документацию)\b",
    re.I,
)


def _terms(text: str) -> set[str]:
    return stub._technologies(text) | stub._keywords(text)


def _default_weight(text: str, required: bool, duty_terms: set[str]) -> int:
    terms = _terms(text)
    connected = bool(terms) and len(terms & duty_terms) * 2 >= len(terms)
    if not required:
        return 2 if connected else 1
    if _CRITICAL_HINT.search(text):
        return 5
    return 4 if connected else 3


def _weight(value, text: str, required: bool, duty_terms: set[str]) -> int:
    if type(value) is int and 1 <= value <= 5:
        return max(3, value) if required else min(value, 2)
    return _default_weight(text, required, duty_terms)

_FALLBACK = {"обязанности", "задачи"}

_PLACEHOLDER = re.compile(
    r"\[\s*(?:уточните|укажите|добавьте|заполните|введите)\b[^\]\n]*\]",
    re.IGNORECASE,
)


def _criterion_text(text: str) -> str:
    text = _PLACEHOLDER.sub("", text)
    text = text.strip(" \t-•*#:.;")
    return _HEADER.sub("", text).strip(" \t-•*#:.;")


def suggest_criteria(vacancy_text: str, *, transport=None) -> list[dict]:
    if not isinstance(vacancy_text, str) or not vacancy_text.strip():
        raise AIModuleError("bad_input", "Введите текст вакансии.")
    primary, duties, unstructured = [], [], []
    section = None
    for line in vacancy_text.splitlines():
        line = line.strip(" \t#*•-")
        header = _HEADER.match(line)
        if header:
            section = header["section"].casefold()
        text = _criterion_text(line)
        if not text:
            continue
        optional = section in _OPTIONAL or bool(_OPTIONAL_HINT.search(text))
        if section in _REQUIREMENTS or (section in _FALLBACK and optional):
            primary.append((text, not optional))
        elif section in _FALLBACK:
            duties.append((text, True))
        elif section is None:
            unstructured.append((text, not optional))
    if primary:
        # Keep the main work as the baseline when the only explicit requirements are extras.
        selected = primary if any(required for _, required in primary) else (duties or unstructured) + primary
    else:
        selected = duties or unstructured
    duty_terms = _terms(" ".join(text for text, _ in duties))
    if any(required for _, required in selected) and not any(not required for _, required in selected):
        explicit_required = {text.casefold() for text, required in primary if required}
        optional_duties = [text for text, _ in duties
                           if _SUPPORTING_DUTY.match(text) and text.casefold() not in explicit_required]
        essential = [text for text, _ in selected if text not in optional_duties]
        if essential and optional_duties:
            selected = [(text, required) for text, required in selected if text not in optional_duties]
            selected.extend((text, False) for text in optional_duties[:3])
    vacancy_text = "\n".join(text for text, _ in selected)
    if not vacancy_text:
        raise AIModuleError("bad_input", "Добавьте конкретные требования в описание вакансии.")
    settings = config.load()
    if settings.mode == "stub":
        raw = []
        for text, required in selected:
            raw.extend({**item, "required": required and item["required"]} for item in stub.suggest(text))
    else:
        reply = complete_json(settings, [{"role": "system", "content": prompts.SUGGEST},
                                         {"role": "user", "content": prompts.tag("vacancy", "\n".join(
                                             f"{'Обязательное' if required else 'Желательное'}: {text}"
                                             for text, required in selected) + (
                                             "\nОсновные обязанности для оценки важности:\n"
                                             + "\n".join(text for text, _ in duties) if duties else ""))}],
                              transport=transport)
        raw = reply.get("criteria")
        if not isinstance(raw, list):
            raise AIModuleError("bad_response", "ИИ вернул некорректный список критериев.")

    result, seen = [], set()
    explicit = {text.casefold().rstrip(".;"): required for text, required in selected}
    for item in raw:
        if not isinstance(item, dict) or not isinstance(item.get("text"), str):
            continue
        text = _criterion_text(item["text"])[:500]
        if not text or text.casefold() in seen:
            continue
        seen.add(text.casefold())
        required = explicit.get(text.casefold(), item.get("required") is not False)
        if _OPTIONAL_HINT.search(text):
            required = False
        result.append({"id": f"c{len(result) + 1}", "text": text, "required": required,
                       "weight": _weight(item.get("weight"), text, required, duty_terms)})
    if len(result) > MAX_CRITERIA:
        relevant = sorted(enumerate(result), key=lambda row: -row[1]["weight"])
        optional = [index for index, row in relevant if not row["required"]][:3]
        chosen = set(optional)
        for index, _ in relevant:
            if len(chosen) == MAX_CRITERIA:
                break
            chosen.add(index)
        result = [row for index, row in enumerate(result) if index in chosen]
    for index, row in enumerate(result, start=1):
        row["id"] = f"c{index}"
    if not result:
        raise AIModuleError("bad_response", "Не удалось выделить критерии из вакансии.")
    return result
