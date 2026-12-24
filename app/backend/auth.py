"""Admin login, logout, sessions and the admin_required guard."""
from functools import wraps

import bcrypt
import click
from flask import Blueprint, jsonify, request, session

from db import connect, execute, query

bp = Blueprint("auth", __name__)
# Compared against when the username is unknown, so both failures take the same time.
_DUMMY = bcrypt.hashpw(b"not-a-real-password", bcrypt.gensalt())


def admin_required(view):
    @wraps(view)
    def wrapper(*args, **kwargs):
        if not session.get("user_id"):
            return jsonify(error="Admin login required."), 401
        return view(*args, **kwargs)
    return wrapper


@bp.post("/api/login")
def login():
    data = request.get_json(silent=True) or {}
    username = str(data.get("username", ""))
    password = str(data.get("password", "")).encode()[:72]
    # public_viewer has no access to System_User, so this lookup needs the admin account.
    with connect("admin") as conn:
        rows = query(conn, "SELECT user_id, username, password_hash FROM System_User WHERE username = %s",
                     (username,))
    stored = rows[0]["password_hash"].encode() if rows else _DUMMY
    try:
        ok = bcrypt.checkpw(password, stored) and bool(rows)
    except ValueError:  # the seed file ships a placeholder, not a real hash
        ok = False
    if not ok:
        return jsonify(error="Wrong username or password."), 401
    session.clear()
    session["user_id"] = rows[0]["user_id"]
    session["username"] = rows[0]["username"]
    return jsonify(username=rows[0]["username"])


@bp.post("/api/logout")
def logout():
    session.clear()
    return jsonify(ok=True)


@bp.get("/api/me")
def me():
    return jsonify(username=session.get("username"))


@click.command("create-admin")
@click.argument("username")
@click.password_option()
def create_admin(username, password):
    """Create an admin account, or reset its password."""
    if not 8 <= len(password.encode()) <= 72:
        raise click.ClickException("Password must be 8 to 72 bytes long.")
    hashed = bcrypt.hashpw(password.encode(), bcrypt.gensalt()).decode()
    with connect("admin") as conn:
        execute(conn, "INSERT INTO System_User (username, password_hash, role) VALUES (%s, %s, 'ADMIN') "
                      "ON DUPLICATE KEY UPDATE password_hash = %s", (username, hashed, hashed))
    click.echo(f"Admin '{username}' is ready.")
