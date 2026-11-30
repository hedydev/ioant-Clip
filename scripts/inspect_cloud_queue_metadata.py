"""Read-only diagnosis of the user-reported operation; no contents, account ID, or network."""
import pathlib,sqlite3,json
db=pathlib.Path.home()/"Library/Application Support/ioant-Clip-V2/library-v2.sqlite3"
target="B964CB8F-2E4C-4F36-87FC-F2D4E46C253A"
with sqlite3.connect(db.resolve().as_uri()+"?mode=ro",uri=True,timeout=3) as c:
    c.execute("PRAGMA query_only=ON")
    c.execute("BEGIN")
    row=c.execute("""SELECT EXISTS(SELECT 1 FROM cloud_dispatches d WHERE d.intent_id=i.id),
      EXISTS(SELECT 1 FROM clips x WHERE x.id=i.clip_id),
      (SELECT COUNT(*) FROM cloud_intent_assets a WHERE a.intent_id=i.id)
      FROM cloud_intents i WHERE upper(i.id)=?""",(target,)).fetchone()
    counts=c.execute("SELECT COUNT(*),(SELECT COUNT(*) FROM cloud_dispatches) FROM cloud_intents").fetchone()
    result={"reportedOperationFound":row is not None,"queueCount":counts[0],"reservedCount":counts[1]}
    if row:result.update({"locallyReserved":bool(row[0]),"localClipExists":bool(row[1]),"pinnedAssetCount":row[2]})
    print("CLOUD_QUEUE_METADATA "+json.dumps(result),flush=True)
    c.rollback()
