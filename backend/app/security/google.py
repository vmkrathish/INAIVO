"""Verifies the Google identity a client obtained through Firebase Authentication.

The client signs in with Google in Firebase and sends the resulting Firebase ID token here. It is verified with Google's own library
(`google.oauth2.id_token.verify_firebase_token`: signature against Google's published certificates, expiry, audience = our Firebase project).
Only the verified claims are trusted. INAIVO does not use Firebase sessions: after this check the application issues its own tokens.
"""
import time
from dataclasses import dataclass

from google.auth import exceptions as google_exceptions
from google.auth.transport import requests as google_requests
from google.oauth2 import id_token as google_id_token

from app.core.config import get_settings
from app.core.errors import AppError, unauthorized

MAX_TOKEN_AGE_SECONDS = 600  # an ID token lives an hour; sign-in must use a fresh one so a leaked old token is useless
_request = google_requests.Request()


@dataclass(frozen=True)
class GoogleIdentity:
    subject: str       # Google's stable account id
    email: str         # verified, lower-cased
    name: str | None


def verify_google_id_token(token: str) -> GoogleIdentity:
    project = get_settings().firebase_project_id
    if not project:
        raise AppError(503, "GOOGLE_NOT_CONFIGURED", "Google sign-in is not set up on this server yet.")
    try:
        claims = google_id_token.verify_firebase_token(token, _request, audience=project, clock_skew_in_seconds=10)
    except google_exceptions.TransportError:
        raise AppError(503, "GOOGLE_UNAVAILABLE", "Google could not be reached to check the sign-in. Try again.")
    except (ValueError, google_exceptions.GoogleAuthError):
        raise unauthorized("The Google sign-in could not be verified. Try again.")
    if not claims or claims.get("iss") != f"https://securetoken.google.com/{project}" or claims.get("aud") != project:
        raise unauthorized("The Google sign-in could not be verified. Try again.")
    firebase = claims.get("firebase") or {}
    google_ids = (firebase.get("identities") or {}).get("google.com") or []
    email = claims.get("email")
    if firebase.get("sign_in_provider") != "google.com" or not google_ids or not email:
        raise unauthorized("Only a Google account can be used here.")
    if claims.get("email_verified") is not True:
        raise unauthorized("This Google account's email address is not verified.")
    if time.time() - float(claims.get("iat", 0)) > MAX_TOKEN_AGE_SECONDS:
        raise unauthorized("The Google sign-in expired. Try again.")
    return GoogleIdentity(subject=str(google_ids[0]), email=str(email).strip().lower(), name=claims.get("name"))
