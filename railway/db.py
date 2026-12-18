# Railway wrapper: database checks before Label Studio loads. Uses the app's own psycopg.
#   db.py check    can we sign in?
#   db.py prepare  first install: mark it as started, or clean up after an interrupted one
# Exit codes: 0 ok, 10 wrong user/password, 11 no such database, 12 not reachable (yet),
#             20 the owner's variables can't be used, 1 anything else.
# The last line is "detail=<one-line reason>". Passwords are never printed.
import os
import re
import sys

import psycopg


def out(rc, detail):
    print("detail=" + " ".join(str(detail).split())[:400])
    sys.exit(rc)


def connect():
    env = os.environ.get
    try:
        return psycopg.connect(
            host=env("POSTGRE_HOST"), port=env("POSTGRE_PORT") or "5432", user=env("POSTGRE_USER"),
            password=env("POSTGRE_PASSWORD"), dbname=env("POSTGRE_NAME"), connect_timeout=10, autocommit=True,
        )
    except psycopg.Error as e:
        msg = str(e)
        if "password authentication failed" in msg or "role " in msg and "does not exist" in msg:
            out(10, f"Postgres refused the user {env('POSTGRE_USER')}")
        if "database " in msg and "does not exist" in msg:
            out(11, f"there is no database called {env('POSTGRE_NAME')}")
        out(12, msg)


def count(cur, table):
    cur.execute("SELECT to_regclass(%s)", (table,))
    if cur.fetchone()[0] is None:
        return 0
    cur.execute(f"SELECT count(*) FROM {table}")
    return cur.fetchone()[0]


def check_owner():
    email = os.environ.get("LABEL_STUDIO_USERNAME", "").strip()
    password = os.environ.get("LABEL_STUDIO_PASSWORD", "")
    if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s.]+", email) or len(email) > 254:
        out(20, "LABEL_STUDIO_USERNAME must be an email address, such as you@example.com")
    if not 12 <= len(password) <= 128:
        out(20, "LABEL_STUDIO_PASSWORD must have 12 to 128 characters")


def prepare(conn):
    cur = conn.cursor()
    users = count(cur, "public.htx_user")
    if users == 0:
        check_owner()
    cur.execute("SELECT to_regclass('railway.install')")
    if cur.fetchone()[0] is not None:
        cur.execute("SELECT status FROM railway.install")
        row = cur.fetchone()
        # Some of Label Studio's migrations can't be repeated once cut off half-way. Start over,
        # but only where this script saw an empty database first and nobody has an account yet.
        if row and row[0] == "installing" and users == 0 and count(cur, "public.project") == 0:
            with conn.transaction():
                cur.execute("SET LOCAL lock_timeout = '60s'")
                cur.execute("DROP SCHEMA public CASCADE")
                cur.execute("CREATE SCHEMA public")
            out(0, "the first install was interrupted before it finished; starting it again")
        out(0, "ok")
    cur.execute("SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace "
                "WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 'v', 'm', 'S')")
    if cur.fetchone()[0] == 0:
        with conn.transaction():
            cur.execute("CREATE SCHEMA IF NOT EXISTS railway")
            cur.execute("CREATE TABLE railway.install (one boolean PRIMARY KEY DEFAULT true CHECK (one), "
                        "status text NOT NULL, owner_id integer, owner_password text)")
            cur.execute("INSERT INTO railway.install (status) VALUES ('installing')")
        out(0, "empty database; first install")
    out(0, "ok")


conn = connect()
if sys.argv[1] == "prepare":
    try:
        prepare(conn)
    except psycopg.Error as e:
        out(1, e)
out(0, "ok")
