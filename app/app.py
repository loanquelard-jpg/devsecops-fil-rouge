import os
import sqlite3
import subprocess

import yaml
from flask import Flask, jsonify, request

app = Flask(__name__)
app.config["SECRET_KEY"] = os.environ.get("SECRET_KEY")

PAYMENT_API_KEY = os.environ.get("PAYMENT_API_KEY")

DB = "cantine.db"


def init_db():
    conn = sqlite3.connect(DB)
    conn.execute("CREATE TABLE IF NOT EXISTS menus (day TEXT, name TEXT, price REAL)")
    conn.execute("INSERT INTO menus VALUES ('lundi', 'Lasagnes', 4.5)")
    conn.commit()
    conn.close()


@app.route("/health")
def health():
    return {"status": "ok"}


@app.route("/menus")
def menus():
    day = request.args.get("day", "lundi")
    conn = sqlite3.connect(DB)
    rows = conn.execute(f"SELECT name, price FROM menus WHERE day = '{day}'").fetchall()
    return jsonify(rows)


@app.route("/ping")
def ping():
    host = request.args.get("host", "localhost")
    result = subprocess.run(f"ping -c 1 {host}", shell=True, capture_output=True, text=True)
    return result.stdout


@app.route("/import", methods=["POST"])
def import_menus():
    data = yaml.load(request.data, Loader=yaml.Loader)
    return {"imported": len(data)}


if __name__ == "__main__":
    init_db()
    app.run(host="0.0.0.0", port=5000, debug=True)
