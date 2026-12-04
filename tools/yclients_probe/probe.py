"""Диагностика (только чтение): какую форму имеют групповые события YClients.
Печатает только названия полей, типы и числа. Имён клиентов не выводит (репозиторий публичный)."""
import os, json, datetime as dt, requests

C = os.environ["YCLIENTS_COMPANY_ID"].strip()
H = {"Authorization": f"Bearer {os.environ['YCLIENTS_PARTNER_TOKEN'].strip()}, User {os.environ['YCLIENTS_USER_TOKEN'].strip()}",
     "Accept": "application/vnd.api.v2+json"}

def shape(x, depth=0):
    if isinstance(x, dict):
        return {k: (shape(v, depth + 1) if depth < 2 else type(v).__name__) for k, v in x.items()}
    if isinstance(x, list):
        return [f"list[{len(x)}]"] + ([shape(x[0], depth + 1)] if x and depth < 2 else [])
    return type(x).__name__

def get(url, **p):
    r = requests.get(url, headers=H, params=p, timeout=30)
    try: body = r.json()
    except Exception: body = None
    return r.status_code, body

today = dt.date.today()
a, b = today - dt.timedelta(days=7), today + dt.timedelta(days=21)
s, body = get(f"https://api.yclients.com/api/v2/companies/{C}/activities", **{"filter[from]": f"{a} 00:00:00", "filter[to]": f"{b} 23:59:59"})
lst = (body or {}).get("data", [])
print("список событий:", s, len(lst))
if lst: print("поля элемента списка:", json.dumps(shape(lst[0]), ensure_ascii=False))
cand = [x for x in lst if "турнир" in json.dumps(x, ensure_ascii=False).lower()] or lst
for x in cand[:3]:
    aid = x["id"]
    s, d = get(f"https://api.yclients.com/api/v1/activity/{C}/{aid}")
    print("---- событие", aid, "карточка:", s)
    data = (d or {}).get("data", {})
    print("поля карточки:", json.dumps(shape(data), ensure_ascii=False))
    print("числа:", {k: v for k, v in data.items() if isinstance(v, (int, float)) and not isinstance(v, bool)})
    for path in (f"/activity/{C}/{aid}/records", f"/activity/{C}/{aid}/clients", f"/activity/{C}/{aid}/visits"):
        s, d = get("https://api.yclients.com/api/v1" + path)
        print("попытка", path.replace(C, "C"), "->", s, json.dumps(shape((d or {}).get("data")), ensure_ascii=False)[:400] if s == 200 else "")
# записи журнала с номером события
page, withact, total, sample = 1, 0, 0, None
while page < 30:
    s, d = get(f"https://api.yclients.com/api/v1/records/{C}", start_date=str(a), end_date=str(b), page=page, count=200)
    batch = (d or {}).get("data", []) or []
    for r in batch:
        total += 1
        if r.get("activity_id"):
            withact += 1; sample = sample or r
    if len(batch) < 200: break
    page += 1
print("записей журнала:", total, "с activity_id:", withact)
if sample: print("поля записи группы:", json.dumps(shape(sample), ensure_ascii=False))
ids = {x["id"] for x in cand[:3]}
