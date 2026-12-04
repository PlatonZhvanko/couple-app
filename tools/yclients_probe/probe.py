"""Диагностика (только чтение): что есть в YClients на 6 декабря. Без имён клиентов."""
import os, requests
from collections import Counter

C = os.environ["YCLIENTS_COMPANY_ID"].strip()
H = {"Authorization": f"Bearer {os.environ['YCLIENTS_PARTNER_TOKEN'].strip()}, User {os.environ['YCLIENTS_USER_TOKEN'].strip()}",
     "Accept": "application/vnd.api.v2+json"}
DAY = "2026-12-06"

def get(url, **p):
    r = requests.get(url, headers=H, params=p, timeout=30)
    return r.status_code, (r.json() if r.content else None)

recs, page = [], 1
while page < 20:
    s, d = get(f"https://api.yclients.com/api/v1/records/{C}", start_date="2026-12-05", end_date="2026-12-07", page=page, count=200)
    batch = (d or {}).get("data", []) or []
    print("страница", page, "статус", s, len(batch))
    recs += batch
    if len(batch) < 200: break
    page += 1
recs = [r for r in recs if str(r.get("datetime", ""))[:10] == DAY]
print("записей журнала за день:", len(recs))
print("по услугам:", Counter((r.get("services") or [{}])[0].get("title", "?") for r in recs).most_common(15))
for r in recs:
    if r.get("activity_id") or any(w in str((r.get("services") or [{}])[0].get("title", "")).lower() for w in ("турнир", "детск", "любител")):
        print("запись:", r.get("datetime"), "корт:", (r.get("staff") or {}).get("name"), "услуга:", (r.get("services") or [{}])[0].get("title"),
              "activity_id:", r.get("activity_id"), "deleted:", r.get("deleted"), "ресурсы:", r.get("resource_instance_ids"), "комм-длина:", len(r.get("comment") or ""))
s, d = get(f"https://api.yclients.com/api/v2/companies/{C}/activities", **{"filter[from]": f"{DAY} 00:00:00", "filter[to]": f"{DAY} 23:59:59"})
for x in (d or {}).get("data", []):
    at = x["attributes"]
    s2, c = get(f"https://api.yclients.com/api/v1/activity/{C}/{x['id']}")
    card = (c or {}).get("data", {}) or {}
    print("событие:", at.get("date"), "длит:", at.get("length"), "услуга:", (card.get("service") or {}).get("title"), "корт:", (card.get("staff") or {}).get("name"),
          "записано:", card.get("records_count"), "/", at.get("capacity"), "ресурсов:", len(card.get("resource_instances") or []),
          "ресурсы:", [i.get("title") for i in card.get("resource_instances") or []],
          "комм:", len(card.get("comment") or ""), "инстр:", len(card.get("instructions") or ""), "услуга.комм:", len((card.get("service") or {}).get("comment") or ""))
