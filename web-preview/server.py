"""Local test page for the web editor: the real studio.html / studio.js with a throwaway database.

Run:   ./run.sh          (opens http://127.0.0.1:8795)
Needs the website project's virtualenv (it imports sync_api.py from there). Nothing here touches real data.
"""
import os, sys, json, zlib, sqlite3, tempfile
W = os.path.expanduser("~/Library/Mobile Documents/com~apple~CloudDocs/One-Auth.net - Webseite/One-Auth.net---Website")
sys.path.insert(0, W)
import flask, flask_login
import sync_api as S
tmp = tempfile.mkdtemp(); dbfile = os.path.join(tmp, "t.db")
def db():
    c = sqlite3.connect(dbfile); c.row_factory = sqlite3.Row; return c
c = db()
c.executescript("""create table users(id integer primary key, email text, suspended int default 0);
create table licenses(id integer primary key, user_id int, product text, tier text, status text);
create table app_tokens(id integer primary key, user_id int, product text, token_hash text, expires_at text);
insert into users(id,email) values (1,'owner@x.com'),(2,'editor@x.com'),(3,'viewer@x.com'),(4,'stranger@x.com');
insert into licenses(user_id, product, tier, status) values (1,'design-studio','plus','active'),(2,'design-studio','free','active');
insert into app_tokens(user_id, product, token_hash, expires_at) values (1,'design-studio','h-tok','2999-01-01T00:00:00Z');""")
c.commit()
app = flask.Flask(__name__, static_folder=os.path.join(W, "static"), static_url_path=""); app.secret_key = "x"
lm = flask_login.LoginManager(app)
class U(flask_login.UserMixin):
    def __init__(s, r): s.id = r["id"]; s.email = r["email"]
@lm.user_loader
def load(i):
    r = db().execute("select * from users where id=?", (int(i),)).fetchone(); return U(r) if r else None
os.environ["SYNC_DIR"] = os.path.join(tmp, "sync")
S.init(app, db=db, now_iso=lambda: __import__("datetime").datetime.now(__import__("datetime").timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
       app_token_hash=lambda t: "h-" + t, api_key_ok=lambda: flask.request.headers.get("X-License-Api-Key") == "key",
       license_effective_status=lambda l: l["status"], license_order="id", instance_dir=tmp, admin_required=lambda f: f)
H = {"X-License-Api-Key": "key", "Authorization": "Bearer tok"}
DEMO = """<!doctype html><html><head><meta charset="utf-8"><title>Demo</title><style>
body{margin:0;font:16px/1.5 -apple-system,system-ui,sans-serif;color:#111;background:#f6f5f1}
nav{display:flex;justify-content:space-between;padding:22px 48px}nav a{margin-left:24px;color:#555;text-decoration:none}
.hero{padding:70px 48px}.hero h1{font-size:56px;line-height:1.05;margin:0 0 16px;max-width:640px}.hero p{max-width:460px;color:#555}
.btn{display:inline-block;margin-top:18px;padding:12px 22px;background:#111;color:#fff;border-radius:8px;text-decoration:none}
.cards{display:grid;grid-template-columns:repeat(3,1fr);gap:18px;padding:0 48px 60px}.card{background:#fff;border-radius:12px;padding:22px;box-shadow:0 1px 3px rgba(0,0,0,.08)}
</style></head><body>
<nav><b>Studio Demo</b><span><a href="#">Work</a><a href="#">About</a><a href="#">Contact</a></span></nav>
<section class="hero"><h1>Design that moves with you.</h1><p>A page to try out comments, pointers, the Edit tab and sharing.</p><a class="btn" href="#">Get started</a></section>
<section class="cards"><div class="card"><h3>Fast</h3><p>Edit and see it live.</p></div><div class="card"><h3>Shared</h3><p>Work on it together.</p></div><div class="card"><h3>Clean</h3><p>Nothing in the way.</p></div></section>
</body></html>"""
doc = {"name": "Demo design", "kind": "prototype", "lastVersionNumber": 1, "messages": [],
       "versions": [{"number": 1, "html": "x", "pages": [{"name": "index.html", "title": "Home", "html": DEMO}], "files": [], "prompt": "x", "at": 1}]}
pack = zlib.compressobj(6, zlib.DEFLATED, -15)
blob = bytes([S.READABLE]) + pack.compress(json.dumps(doc).encode()) + pack.flush()
pid = PID = "abcdefgh1234"



from flask import redirect
PORT = 8795
@app.route("/")
def home():
    return """<!doctype html><meta charset=utf-8><title>Web editor test page</title>
<style>body{font:15px/1.6 ui-monospace,Menlo,monospace;max-width:640px;margin:56px auto;padding:0 20px;color:#111;background:#f6f5f1}
a{display:block;padding:14px 16px;margin:8px 0;border:1px solid #ccc;color:#111;text-decoration:none}a:hover{background:#eceae4}small{color:#777;display:block}h1{font-size:20px}</style>
<h1>Web editor test page</h1><p>Sign in as one person per browser profile (cookies are shared in one profile).</p>
<a href="/_login/1?next=/studio/%s">Owner<small>owner@x.com: edit, share, comment</small></a>
<a href="/_login/2?next=/studio/%s">Editor <small>editor@x.com: shared with edit rights</small></a>
<a href="/_share/guest">Guest link<small>opens the comment link: view and comment as a guest. Use another browser or a private window</small></a>
""" % (PID, PID)

@app.route("/_login/<int:i>")
def _login_next(i):
    flask_login.login_user(load(i))
    return redirect(flask.request.args.get("next") or "/")

@app.route("/_share/guest")
def _guest():
    # the owner's comment link, created on demand
    c = app.test_client(); c.get("/_login/1")
    c.post(f"/api/my/sync/{PID}/shares", json={"email": "editor@x.com", "role": "editor"})
    link = c.post(f"/api/my/sync/{PID}/link", json={"comment": True}).get_json()["link"]
    return redirect(link)

if __name__ == "__main__":
    app.test_client().put(f"/api/v1/sync/projects/{pid}", data=blob, headers=H)
    print(f"Test page: http://127.0.0.1:{PORT}")
    app.run(port=PORT)
