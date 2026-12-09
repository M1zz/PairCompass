#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
App Store Connect 인앱 상품을 이 표에 맞춘다. 기본은 미리 보기, --apply 로 올린다.

    python3 scripts/asc_iap.py            # 무엇이 바뀌는지 보기
    python3 scripts/asc_iap.py --apply    # 올리기

무료 · Pro 한 칸 (2026-12-09 사용자 결정). 가격은 한국 원화가 기준, 다른 지역은 애플 환산.
    com.devkoan.PairCompass.pro.yearly   Pro 연 구독 ₩12,000 · 첫 해 ₩6,000 (한 번에 내는 방식)
    com.devkoan.PairCompass.pro          Pro 평생 ₩29,000 (비소모성)
    com.devkoan.PairCompass.gift.pro     Pro 선물 ₩29,000 (소모성, 값 = Pro 평생)
    com.devkoan.PairCompass.tip.*        응원 ₩1,100 · ₩3,300 · ₩5,500 (소모성)

맞추는 것: 없는 상품 만들기(값 · 전 지역 판매), 이름 · 설명(ko · en-US), 심사 메모,
연 구독 첫 해 할인, 심사 이미지(docs/screenshots/iap-review/<상품 ID>.png 가 있고 아직 안 올렸으면).
불타는내인생 scripts/asc_iap.py 를 옮겨 왔다 — 미국 달러 대신 한국 원화가 기준인 것이 다르다.
"""

import hashlib
import os
import sys
import urllib.request

from asc import APP_ID, all_pages, call

HERE = os.path.dirname(os.path.abspath(__file__))
SHOTS = os.path.join(HERE, "..", "docs", "screenshots", "iap-review")
BASE = "KOR"
B = "com.devkoan.PairCompass"

YEARLY = f"{B}.pro.yearly"
LIFETIME = f"{B}.pro"
GIFT = f"{B}.gift.pro"

# 상품 → (종류, 원화 값)
ONE_TIME = {
    LIFETIME: ("NON_CONSUMABLE", "29000"),
    GIFT: ("CONSUMABLE", "29000"),
    f"{B}.tip.small": ("CONSUMABLE", "1100"),
    f"{B}.tip.medium": ("CONSUMABLE", "3300"),
    f"{B}.tip.large": ("CONSUMABLE", "5500"),
}
SUBSCRIPTION = (YEARLY, "12000")
FIRST_YEAR = "6000"
GROUP_NAME = "PairCompass Pro"
GROUP_TITLE = {"ko": "서로나침반 Pro", "en-US": "PairCompass Pro"}

# 이름 30자 · 설명 45자 안
TEXT = {
    YEARLY: {"ko": ("서로나침반 Pro (1년)", "바라본 기록, 위젯, 여러 그룹, 알리기"),
             "en-US": ("PairCompass Pro (1 Year)", "Look history, widgets, groups, nudges")},
    LIFETIME: {"ko": ("서로나침반 Pro 평생", "한 번 사면 Pro를 평생 써요"),
               "en-US": ("PairCompass Pro Lifetime", "Pay once, keep Pro for life")},
    GIFT: {"ko": ("Pro 선물하기", "소중한 사람에게 Pro 평생을 선물해요"),
           "en-US": ("Gift PairCompass Pro", "Give someone Pro for life")},
    f"{B}.tip.small": {"ko": ("작은 응원", "개발자에게 작은 응원을 보내요"),
                       "en-US": ("Small Tip", "Send the developer a small thank-you")},
    f"{B}.tip.medium": {"ko": ("응원", "개발자에게 응원을 보내요"),
                        "en-US": ("Tip", "Send the developer a thank-you")},
    f"{B}.tip.large": {"ko": ("큰 응원", "개발자에게 큰 응원을 보내요"),
                       "en-US": ("Big Tip", "Send the developer a big thank-you")},
}

PLACE = "Group tab (bottom right) > Plans & Support"
NOTES = {
    "subscription": ("Auto-renewable yearly subscription that unlocks PairCompass Pro: the history of when group members "
                     "looked your way, home and lock screen widgets, joining more than one group, and 'Let them know' "
                     f"notifications. Everything that was free stays free. Find it in {PLACE} > PairCompass Pro, or by "
                     "tapping any row marked Pro."),
    "lifetime": f"One-time purchase that unlocks PairCompass Pro for life. Paywall (Lifetime option) in {PLACE} > PairCompass Pro.",
    "tip": f"Optional tip that unlocks nothing. {PLACE} > the tip row.",
    "gift": ("Consumable gift purchase. The buyer does not get anything unlocked themselves. After the purchase the app takes "
             f"one App Store offer code (a free one-time offer code for the non-consumable {LIFETIME}, created in App Store "
             "Connect) and shows an App Store redeem link for the buyer to send. The recipient taps the link and redeems it "
             "in the App Store, which unlocks Pro. The app never unlocks anything with its own codes. "
             f"Location: {PLACE} > Send a Gift."),
}


def note(pid):
    if pid == YEARLY:
        return NOTES["subscription"]
    if pid == GIFT:
        return NOTES["gift"]
    if ".tip." in pid:
        return NOTES["tip"]
    return NOTES["lifetime"]


def check():
    errors = [f"{pid} {loc}: {n} / {d}" for pid, t in TEXT.items() for loc, (n, d) in t.items()
              if len(n) > 30 or len(d) > 45]
    if errors:
        sys.exit("❌ 길이 제한을 넘는다\n" + "\n".join(errors))


# MARK: - 이름 · 설명 · 메모

def sync_localizations(kind, owner, wanted, apply, label):
    list_path, res, rel, rel_type = {
        "iap": (f"/v2/inAppPurchases/{owner}/inAppPurchaseLocalizations?limit=200",
                "inAppPurchaseLocalizations", "inAppPurchaseV2", "inAppPurchases"),
        "sub": (f"/v1/subscriptions/{owner}/subscriptionLocalizations?limit=200",
                "subscriptionLocalizations", "subscription", "subscriptions"),
        "group": (f"/v1/subscriptionGroups/{owner}/subscriptionGroupLocalizations?limit=200",
                  "subscriptionGroupLocalizations", "subscriptionGroup", "subscriptionGroups"),
    }[kind]
    have = {x["attributes"]["locale"]: x for x in all_pages(list_path)}
    n = 0
    for locale, attrs in wanted.items():
        cur = have.get(locale)
        if cur and all(cur["attributes"].get(k) == v for k, v in attrs.items()):
            continue
        n += 1
        print(f"  {'고침' if cur else '새로'} {label} {locale}: {attrs['name']}")
        if not apply:
            continue
        if cur:
            call("PATCH", f"/v1/{res}/{cur['id']}", {"data": {"type": res, "id": cur["id"], "attributes": attrs}})
        else:
            call("POST", f"/v1/{res}", {"data": {"type": res, "attributes": {"locale": locale, **attrs},
                                                 "relationships": {rel: {"data": {"type": rel_type, "id": owner}}}}})
    return n


def wanted_text(pid):
    return {loc: {"name": n, "description": d} for loc, (n, d) in TEXT[pid].items()}


def sync_note(kind, item, apply):
    pid = item["attributes"]["productId"]
    if (item["attributes"].get("reviewNote") or "") == note(pid):
        return 0
    print(f"  심사 메모 {pid}")
    if apply:
        res, path = ("inAppPurchases", f"/v2/inAppPurchases/{item['id']}") if kind == "iap" \
            else ("subscriptions", f"/v1/subscriptions/{item['id']}")
        call("PATCH", path, {"data": {"type": res, "id": item["id"], "attributes": {"reviewNote": note(pid)}}})
    return 1


def sync_shot(kind, item, apply):
    pid = item["attributes"]["productId"]
    path = os.path.join(SHOTS, f"{pid}.png")
    if not os.path.exists(path):
        print(f"  ⚠️ 심사 이미지 없음: docs/screenshots/iap-review/{pid}.png")
        return 0
    res, rel, rel_type, get = {
        "iap": ("inAppPurchaseAppStoreReviewScreenshots", "inAppPurchaseV2", "inAppPurchases",
                f"/v2/inAppPurchases/{item['id']}/appStoreReviewScreenshot"),
        "sub": ("subscriptionAppStoreReviewScreenshots", "subscription", "subscriptions",
                f"/v1/subscriptions/{item['id']}/appStoreReviewScreenshot"),
    }[kind]
    if call("GET", get).get("data"):
        return 0
    print(f"  심사 이미지 {pid}")
    if not apply:
        return 1
    data = open(path, "rb").read()
    r = call("POST", f"/v1/{res}", {"data": {"type": res,
        "attributes": {"fileName": os.path.basename(path), "fileSize": len(data)},
        "relationships": {rel: {"data": {"type": rel_type, "id": item["id"]}}}}})["data"]
    for op in r["attributes"]["uploadOperations"]:
        chunk = data[op["offset"]:op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=chunk, method=op["method"],
                                     headers={h["name"]: h["value"] for h in op["requestHeaders"]})
        urllib.request.urlopen(req).read()
    call("PATCH", f"/v1/{res}/{r['id']}", {"data": {"type": res, "id": r["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return 1


# MARK: - 만들기

def all_territories():
    return [{"type": "territories", "id": t["id"]} for t in all_pages("/v1/territories?limit=200")]


def create_iap(pid, kind, won):
    print(f"  새 상품 {pid} ({kind}, ₩{won})")
    iap = call("POST", "/v2/inAppPurchases", {"data": {"type": "inAppPurchases", "attributes": {
        "name": pid, "productId": pid, "inAppPurchaseType": kind, "reviewNote": note(pid)},
        "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}}}})["data"]
    point = next(p["id"] for p in all_pages(f"/v2/inAppPurchases/{iap['id']}/pricePoints?filter[territory]={BASE}&limit=200")
                 if float(p["attributes"]["customerPrice"]) == float(won))
    call("POST", "/v1/inAppPurchasePriceSchedules", {
        "data": {"type": "inAppPurchasePriceSchedules", "relationships": {
            "inAppPurchase": {"data": {"type": "inAppPurchases", "id": iap["id"]}},
            "baseTerritory": {"data": {"type": "territories", "id": BASE}},
            "manualPrices": {"data": [{"type": "inAppPurchasePrices", "id": "${p0}"}]}}},
        "included": [{"type": "inAppPurchasePrices", "id": "${p0}", "attributes": {"startDate": None},
                      "relationships": {"inAppPurchasePricePoint": {"data": {
                          "type": "inAppPurchasePricePoints", "id": point}}}}]})
    call("POST", "/v1/inAppPurchaseAvailabilities", {"data": {
        "type": "inAppPurchaseAvailabilities", "attributes": {"availableInNewTerritories": True},
        "relationships": {"inAppPurchase": {"data": {"type": "inAppPurchases", "id": iap["id"]}},
                          "availableTerritories": {"data": all_territories()}}}})
    return iap


def equalized_points(sub_id, won):
    base = next(p for p in all_pages(f"/v1/subscriptions/{sub_id}/pricePoints?filter[territory]={BASE}&limit=200")
                if float(p["attributes"]["customerPrice"]) == float(won))
    points = {BASE: base["id"]}
    for p in all_pages(f"/v1/subscriptionPricePoints/{base['id']}/equalizations?include=territory&limit=200"):
        points.setdefault(p["relationships"]["territory"]["data"]["id"], p["id"])
    return points


def ensure_group(apply):
    groups = all_pages(f"/v1/apps/{APP_ID}/subscriptionGroups?limit=50")
    if groups:
        return groups[0]
    print(f"  새 구독 묶음 {GROUP_NAME}")
    if not apply:
        return None
    return call("POST", "/v1/subscriptionGroups", {"data": {"type": "subscriptionGroups",
        "attributes": {"referenceName": GROUP_NAME},
        "relationships": {"app": {"data": {"type": "apps", "id": APP_ID}}}}})["data"]


def create_subscription(group, pid, won):
    print(f"  새 구독 {pid} (1년, ₩{won})")
    sub = call("POST", "/v1/subscriptions", {"data": {"type": "subscriptions", "attributes": {
        "name": pid, "productId": pid, "familySharable": False, "subscriptionPeriod": "ONE_YEAR",
        "reviewNote": note(pid), "groupLevel": 1},
        "relationships": {"group": {"data": {"type": "subscriptionGroups", "id": group["id"]}}}}})["data"]
    call("POST", "/v1/subscriptionAvailabilities", {"data": {
        "type": "subscriptionAvailabilities", "attributes": {"availableInNewTerritories": True},
        "relationships": {"subscription": {"data": {"type": "subscriptions", "id": sub["id"]}},
                          "availableTerritories": {"data": all_territories()}}}})
    points = equalized_points(sub["id"], won)
    from concurrent.futures import ThreadPoolExecutor

    def post(tp):
        t, point = tp
        call("POST", "/v1/subscriptionPrices", {"data": {"type": "subscriptionPrices",
            "attributes": {"preserveCurrentPrice": False, "startDate": None},
            "relationships": {"subscription": {"data": {"type": "subscriptions", "id": sub["id"]}},
                              "subscriptionPricePoint": {"data": {"type": "subscriptionPricePoints", "id": point}},
                              "territory": {"data": {"type": "territories", "id": t}}}}})
    with ThreadPoolExecutor(6) as ex:
        list(ex.map(post, points.items()))
    print(f"    값 {len(points)}개 지역")
    return sub


def sync_first_year(sub, apply):
    if call("GET", f"/v1/subscriptions/{sub['id']}/introductoryOffers?limit=1")["data"]:
        return 0
    print(f"  첫 해 할인 ₩{FIRST_YEAR}")
    if not apply:
        return 1
    points = equalized_points(sub["id"], FIRST_YEAR)
    avail = call("GET", f"/v1/subscriptions/{sub['id']}/subscriptionAvailability")["data"]["id"]
    sold = {t["id"] for t in all_pages(f"/v1/subscriptionAvailabilities/{avail}/availableTerritories?limit=200")}
    from concurrent.futures import ThreadPoolExecutor

    def post(t):
        if t not in points:
            print(f"    ⚠️ {t}: 같은 값 환산이 없어 건너뜀")
            return
        call("POST", "/v1/subscriptionIntroductoryOffers", {"data": {
            "type": "subscriptionIntroductoryOffers",
            "attributes": {"duration": "ONE_YEAR", "offerMode": "PAY_UP_FRONT", "numberOfPeriods": 1, "startDate": None},
            "relationships": {"subscription": {"data": {"type": "subscriptions", "id": sub["id"]}},
                              "territory": {"data": {"type": "territories", "id": t}},
                              "subscriptionPricePoint": {"data": {"type": "subscriptionPricePoints", "id": points[t]}}}}})
    with ThreadPoolExecutor(6) as ex:
        list(ex.map(post, sorted(sold)))
    return 1


def main():
    apply = "--apply" in sys.argv
    check()
    n = 0
    iaps = {x["attributes"]["productId"]: x for x in all_pages(f"/v1/apps/{APP_ID}/inAppPurchasesV2?limit=200")}
    for pid, (kind, won) in ONE_TIME.items():
        if pid not in iaps:
            n += 1
            if apply:
                iaps[pid] = create_iap(pid, kind, won)
            else:
                print(f"  새 상품 {pid} ({kind}, ₩{won})")
                continue
        item = iaps[pid]
        n += sync_localizations("iap", item["id"], wanted_text(pid), apply, pid)
        n += sync_note("iap", item, apply)
        n += sync_shot("iap", item, apply)

    group = ensure_group(apply)
    pid, won = SUBSCRIPTION
    if group is None:
        print(f"  새 구독 {pid} (1년, ₩{won})")
        n += 2
    else:
        n += sync_localizations("group", group["id"], {loc: {"name": t} for loc, t in GROUP_TITLE.items()},
                                apply, "구독 묶음")
        have = {s["attributes"]["productId"]: s
                for s in all_pages(f"/v1/subscriptionGroups/{group['id']}/subscriptions?limit=50")}
        if pid not in have:
            n += 1
            if apply:
                have[pid] = create_subscription(group, pid, won)
        if pid in have:
            sub = have[pid]
            n += sync_localizations("sub", sub["id"], wanted_text(pid), apply, pid)
            n += sync_note("sub", sub, apply)
            n += sync_first_year(sub, apply)
            n += sync_shot("sub", sub, apply)

    print(f"{'✅ 올림' if apply else '📝 바뀔 것 (--apply 로 올린다)'}: {n}건")


if __name__ == "__main__":
    main()
