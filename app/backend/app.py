"""Flask entry point:  flask --app app/backend/app run --debug"""
import os
import secrets
import sys
from datetime import date, datetime
from decimal import Decimal
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import mysql.connector
from flask import Flask, jsonify, request
from flask.json.provider import DefaultJSONProvider
from werkzeug.exceptions import HTTPException

import analytics
import auth
import entities

FRONTEND = Path(__file__).resolve().parents[1] / "frontend"


class JSON(DefaultJSONProvider):
    sort_keys = False  # keep SQL column order for the tables in the UI

    @staticmethod
    def default(o):
        if isinstance(o, Decimal):
            return float(o)
        if isinstance(o, datetime):
            return o.isoformat(sep=" ")
        if isinstance(o, date):
            return o.isoformat()
        return DefaultJSONProvider.default(o)


# MySQL error number -> (HTTP status, message). 1644 is a SIGNAL from a trigger or procedure.
DB_ERRORS = {
    1062: (409, "That record already exists (duplicate value in a unique field)."),
    1451: (409, "Other records still refer to this one, so it cannot be changed or deleted."),
    1452: (400, "A referenced record does not exist."),
    3819: (400, "A database rule rejected these values (check teams, winner, status and ranges)."),
    4025: (400, "A database rule rejected these values."),
    1048: (400, "A required value is missing."),
    1264: (400, "A number is out of range."),
    1265: (400, "A value is not one of the allowed options."),
    1292: (400, "A date or number is in the wrong format."),
    1366: (400, "A value has the wrong type."),
    1406: (400, "A text value is too long."),
    1142: (403, "This account is not allowed to do that."),
    3140: (400, "Invalid draft or statistics data."),
}


def create_app():
    app = Flask(__name__, static_folder=str(FRONTEND), static_url_path="")
    app.json = JSON(app)
    app.config.update(SECRET_KEY=os.getenv("SECRET_KEY") or secrets.token_hex(32),
                      SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Strict")
    app.register_blueprint(auth.bp)
    app.register_blueprint(analytics.bp)
    app.register_blueprint(entities.bp)
    app.cli.add_command(auth.create_admin)

    @app.get("/")
    def home():
        return app.send_static_file("index.html")

    @app.before_request
    def json_only_writes():
        # A cross-site HTML form cannot send application/json, which blocks CSRF.
        if request.path.startswith("/api/") and request.method in ("POST", "PUT", "DELETE"):
            if not request.is_json:
                return jsonify(error="Requests must be JSON."), 415
            if request.method != "DELETE" and request.path != "/api/logout" \
                    and not isinstance(request.get_json(silent=True), dict):
                return jsonify(error="Invalid JSON body."), 400

    @app.errorhandler(entities.Rejected)
    def rejected(e):
        return jsonify(error=str(e)), 400

    @app.errorhandler(mysql.connector.Error)
    def database_error(e):
        if e.errno == 1644:
            return jsonify(error=e.msg), 400
        if e.errno in DB_ERRORS:
            status, message = DB_ERRORS[e.errno]
            return jsonify(error=message), status
        app.logger.error("Database error %s: %s", e.errno, e.msg)
        return jsonify(error="Database error. See the server log."), 500

    @app.errorhandler(HTTPException)
    def http_error(e):
        return jsonify(error=e.description), e.code

    return app


app = create_app()
