import os
import sqlite3

import yaml
from flask import Flask, jsonify, request

app = Flask(__name__)
app.config["SECRET_KEY"] = os.environ.get("SECRET_KEY")

PAYMENT_API_KEY = os.environ.get("PAYMENT_API_KEY")

# Chemin de la base configurable : dans l'image, /data est le seul dossier inscriptible.
DB = os.environ.get("CANTINE_DB", "cantine.db")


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
    # Requête paramétrée : la valeur de day n'est jamais interprétée comme du SQL.
    rows = conn.execute("SELECT name, price FROM menus WHERE day = ?", (day,)).fetchall()
    conn.close()
    return jsonify(rows)


# Route /ping supprimée : une API de menus n'a aucun besoin d'exécuter des commandes système.


@app.route("/import", methods=["POST"])
def import_menus():
    # safe_load : construit uniquement des types simples (dict, list, str...), jamais d'objets Python.
    data = yaml.safe_load(request.data)
    return {"imported": len(data)}


if __name__ == "__main__":
    init_db()
    # host 0.0.0.0 obligatoire dans un conteneur pour être joignable via le port publié ;
    # l'exposition se contrôle au niveau réseau (docker -p, Service K8s), pas dans l'app.
    # Debug désactivé par défaut, activable en local uniquement avec FLASK_DEBUG=1.
    app.run(host="0.0.0.0", port=5000, debug=os.environ.get("FLASK_DEBUG") == "1")  # nosemgrep: python.flask.security.audit.app-run-param-config.avoid_app_run_with_bad_host
