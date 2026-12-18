# Railway wrapper: the owner's account, created after the migrations and before the app serves.
# Upstream's `label-studio init` isn't used: cut off half-way it leaves an owner without admin
# rights, a changed LABEL_STUDIO_USERNAME makes a second admin, and an email with capitals can
# never sign in (the sign-in form lowercases it).
#   nobody has an account yet      -> create the owner, the organization and the invitation link
#   LABEL_STUDIO_PASSWORD changed  -> set it for the owner (there is no password email)
#   otherwise                      -> change nothing; a password set inside Label Studio stays
import os
import sys

sys.path.insert(0, "/label-studio/label_studio")
sys.path.insert(0, "/label-studio")
import django

django.setup()

from django.contrib.auth.hashers import check_password, make_password
from django.db import connection, transaction
from organizations.models import Organization
from users.models import User

email = os.environ.get("LABEL_STUDIO_USERNAME", "").strip().lower()
password = os.environ.get("LABEL_STUDIO_PASSWORD", "")


def log(text):
    print("[railway] " + text, flush=True)


with transaction.atomic(), connection.cursor() as cur:
    cur.execute("CREATE SCHEMA IF NOT EXISTS railway")
    cur.execute("CREATE TABLE IF NOT EXISTS railway.install (one boolean PRIMARY KEY DEFAULT true CHECK (one), "
                "status text NOT NULL, owner_id integer, owner_password text)")
    cur.execute("LOCK TABLE railway.install IN EXCLUSIVE MODE")
    cur.execute("SELECT owner_id, owner_password FROM railway.install")
    row = cur.fetchone() or (None, None)
    owner_id, applied = row
    owner = User.objects.filter(pk=owner_id).first() if owner_id else None

    if not User.objects.exists():
        owner = User.objects.create_superuser(email, password)
        owner.username = email.split("@")[0]
        org = Organization.objects.first()
        if org:
            org.add_user(owner)
        else:
            org = Organization.create_organization(created_by=owner, title="Label Studio")
        owner.active_organization = org
        owner.save()
        applied = make_password(password)
        log(f"created the owner account {email}")
    elif owner is None:
        log("accounts already exist; LABEL_STUDIO_USERNAME and LABEL_STUDIO_PASSWORD are not used")
    else:
        if email and email != owner.email:
            log("LABEL_STUDIO_USERNAME changed, but the owner's email stays as it is; change it in /admin")
        if applied and not check_password(password, applied):
            if 12 <= len(password) <= 128:
                owner.set_password(password)
                owner.save()
                applied = make_password(password)
                log("LABEL_STUDIO_PASSWORD changed: the owner's password is now the new one")
            else:
                log("LABEL_STUDIO_PASSWORD changed but needs 12 to 128 characters; the password stays as it was")
    cur.execute("INSERT INTO railway.install (status, owner_id, owner_password) VALUES ('done', %s, %s) "
                "ON CONFLICT (one) DO UPDATE SET status = 'done', owner_id = EXCLUDED.owner_id, "
                "owner_password = EXCLUDED.owner_password", (owner.pk if owner else None, applied))
