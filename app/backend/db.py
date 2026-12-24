"""MySQL access. Every value goes to the server as a bound parameter of a prepared statement."""
import os
from contextlib import contextmanager
from pathlib import Path

import mysql.connector
from dotenv import load_dotenv
from flask import has_request_context, session

load_dotenv(Path(__file__).resolve().parents[2] / ".env")


@contextmanager
def connect(role=None):
    """One fresh connection per unit of work.

    role: 'admin' (worlds_admin account) or 'viewer' (public_viewer account).
    Defaults to the caller's login state. Admin connections carry @app_user_id so the
    audit triggers record who made the change; closing the connection resets it.
    """
    user_id = session.get("user_id") if has_request_context() else None
    role = role or ("admin" if user_id else "viewer")
    prefix = "DB_ADMIN" if role == "admin" else "DB_VIEWER"
    conn = mysql.connector.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=int(os.getenv("DB_PORT", "3306")),
        database=os.getenv("DB_NAME", "poro_worlds"),
        user=os.environ[f"{prefix}_USER"],
        password=os.environ[f"{prefix}_PASSWORD"],
        autocommit=True,
    )
    try:
        if role == "admin" and user_id:
            execute(conn, "SET @app_user_id = %s", (user_id,))
        yield conn
    finally:
        conn.close()


def query(conn, sql, params=()):
    cur = conn.cursor(prepared=True)
    try:
        cur.execute(sql, tuple(params))
        names = [d[0] for d in cur.description]
        return [dict(zip(names, row)) for row in cur.fetchall()]
    finally:
        cur.close()


def execute(conn, sql, params=()):
    cur = conn.cursor(prepared=True)
    try:
        cur.execute(sql, tuple(params))
        return cur.lastrowid, cur.rowcount
    finally:
        cur.close()


def call(conn, procedure, args):
    """CALL a stored procedure (arguments are escaped by the driver). Returns its result rows."""
    cur = conn.cursor()
    try:
        cur.callproc(procedure, args)
        rows = []
        for result in cur.stored_results():
            names = [d[0] for d in result.description]
            rows += [dict(zip(names, r)) for r in result.fetchall()]
        return rows
    finally:
        cur.close()
