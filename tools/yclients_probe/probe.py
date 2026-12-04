"""Диагностика (только чтение): групповые события-турниры YClients и кто на них записан.
Печатает названия событий и числа. Имён клиентов не выводит (репозиторий публичный)."""
import os, datetime as dt, requests
from collections import defaultdict

C = os.environ["YCLIENTS_COMPANY_ID"].strip()
H = {"Authorization": f"Bearer {os.environ['YCLIENTS_PARTNER_TOKEN'].strip()}, User {os.environ['YCLIENTS_USER_TOKEN'].strip()}",
     "Accept": "application/vnd.api.v2+json"}

def get(url, **p):
    r = requests.get(url, headers=H, params=p, timeout=30)
    return r.status_code, (r.json() if r.content else None)

today = dt.date.today()
a, b = today - dt.timedelta(days=7), today + dt.timedelta(days=21)
s, body = get(f"https://api.yclients.com/api/v2/companies/{C}/activities", **{"filter[from]": f"{a} 00:00:00", "filter[to]": f"{b} 23:59:59"})
lst = (body or {}).get("data", [])
recs, page = [], 1
while page < 40:
    s, d = get(f"https://api.yclients.com/api/v1/records/{C}", start_date=str(a), end_date=str(b), page=page, count=200)
    batch = (d or {}).get("data", []) or []
    recs += batch
    if len(batch) < 200: break
    page += 1
by_act = defaultdict(list)
for r in recs:
    if r.get("activity_id"): by_act[r["activity_id"]].append(r)
print("событий:", len(lst), "записей:", len(recs), "событий с записями:", len(by_act))
shown = 0
for x in lst:
    aid = int(x["id"]); at = x["attributes"]
    s, d = get(f"https://api.yclients.com/api/v1/activity/{C}/{aid}")
    card = (d or {}).get("data", {}) or {}
    title = ((card.get("service") or {}).get("title") or "")
    if not any(w in title.lower() for w in ("турнир", "детск", "любител")): continue
    rs = by_act.get(aid, [])
    # записи на том же корте и времени, но без номера события
    same = [r for r in recs if not r.get("activity_id") and r.get("staff_id") == at.get("staff_id")
            and abs((dt.datetime.fromisoformat(r["datetime"]).timestamp()) - at["timestamp"]) < 900]
    print(f"«{title}» id={aid} дата={at.get('date')} длит={at.get('length')} список.clients_count={at.get('clients_count')}"
          f" карточка.records_count={card.get('records_count')} capacity={at.get('capacity')}"
          f" | записей с activity_id: {len(rs)} (удалённых {sum(1 for r in rs if r.get('deleted'))})"
          f" | на том же корте/времени без номера: {len(same)}")
    shown += 1
    if shown >= 25: break
