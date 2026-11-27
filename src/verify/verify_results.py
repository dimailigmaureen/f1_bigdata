import argparse
import pathlib
import sys

import pandas as pd

KNOWN_DRIVERS = ["lewis-hamilton", "michael-schumacher", "max-verstappen", "alain-prost", "ayrton-senna"]


def recompute_pole_win_by_decade(bronze: pathlib.Path) -> pd.DataFrame:
    res = pd.read_csv(bronze / "f1db-races-race-results.csv", low_memory=False)
    races = pd.read_csv(bronze / "f1db-races.csv", usecols=["id", "grandPrixId"])
    res = res.merge(races, left_on="raceId", right_on="id")

    # Mêmes règles métier que le silver, réécrites indépendamment
    res = res[(res["grandPrixId"] != "indianapolis") & (~res["sharedCar"].astype(bool))]
    res = res[res["gridPositionNumber"].notna() | (res["gridPositionText"] == "PL")]

    pole = res[res["gridPositionNumber"] == 1].groupby("raceId")["driverId"].first()
    winner = res[res["positionNumber"] == 1].groupby("raceId")["driverId"].first()
    winner_grid = res[res["positionNumber"] == 1].groupby("raceId")["gridPositionNumber"].first()
    year = res.groupby("raceId")["year"].first()

    df = pd.DataFrame({"pole": pole, "winner": winner, "winner_grid": winner_grid, "year": year}).dropna(
        subset=["pole", "winner"]
    )
    df["decade"] = (df["year"] // 10 * 10).astype(int)
    df["pole_won"] = df["pole"] == df["winner"]
    df["top3"] = df["winner_grid"] <= 3

    out = df.groupby("decade").agg(races=("pole_won", "size"), pole_wins=("pole_won", "sum"), top3=("top3", "sum"))
    out["pole_win_pct"] = (100 * out["pole_wins"] / out["races"]).round(1)
    out["win_from_top3_pct"] = (100 * out["top3"] / out["races"]).round(1)
    return out.drop(columns="top3").reset_index()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default="data", help="dossier contenant bronze/ et gold/")
    args = parser.parse_args()
    root = pathlib.Path(args.root)
    ok = True

    # ---- Contrôle 1 : gold vs recalcul pandas ----
    expected = recompute_pole_win_by_decade(root / "bronze")
    gold = pd.read_parquet(root / "gold" / "pole_win_by_decade.parquet")
    cols = ["decade", "races", "pole_wins", "pole_win_pct", "win_from_top3_pct"]
    merged = gold[cols].merge(expected[cols], on="decade", how="outer", suffixes=("_gold", "_check"))
    merged["match"] = True
    for c in cols[1:]:
        merged["match"] &= (merged[f"{c}_gold"] - merged[f"{c}_check"]).abs() < 1e-9
    print("== Contrôle 1 : gold.pole_win_by_decade vs recalcul pandas depuis le bronze")
    print(merged.to_string(index=False))
    ok &= bool(merged["match"].all())

    # ---- Contrôle 2 : victoires par pilote vs totaux publiés par F1DB ----
    raw = pd.read_csv(root / "bronze" / "f1db-races-race-results.csv", low_memory=False)
    drivers = pd.read_csv(root / "bronze" / "f1db-drivers.csv", index_col="id")
    wins = raw[raw["positionNumber"] == 1].groupby("driverId").size()
    check = pd.DataFrame(
        {
            "wins_recomputed": wins.reindex(KNOWN_DRIVERS).fillna(0).astype(int),
            "f1db_totalRaceWins": drivers.loc[KNOWN_DRIVERS, "totalRaceWins"].astype(int),
        }
    )
    check["match"] = check["wins_recomputed"] == check["f1db_totalRaceWins"]
    print("\n== Contrôle 2 : victoires recomptées vs drivers.totalRaceWins (F1DB)")
    print(check.to_string())
    ok &= bool(check["match"].all())

    print("\nRESULTAT :", "OK - tous les contrôles concordent" if ok else "ECHEC - voir les lignes match=False")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
