def test_register_login_and_me(client):
    response = client.post(
        "/api/v1/auth/register",
        json={
            "email": "New.User@Example.com",
            "password": "Customer123!",
            "full_name": "New User",
            "phone": "+1-415-555-0199",
        },
    )
    assert response.status_code == 201, response.text
    body = response.json()
    assert body["user"]["email"] == "new.user@example.com"
    assert body["user"]["role"] == "customer"
    assert body["token_type"] == "bearer"
    assert body["expires_in"] > 0

    token = body["access_token"]
    me = client.get("/api/v1/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert me.status_code == 200
    assert me.json()["full_name"] == "New User"

    login = client.post(
        "/api/v1/auth/login",
        json={"email": "NEW.USER@example.com", "password": "Customer123!"},
    )
    assert login.status_code == 200
    assert login.json()["user"]["id"] == body["user"]["id"]


def test_duplicate_email_is_a_conflict(client):
    payload = {
        "email": "duplicate@example.com",
        "password": "Customer123!",
        "full_name": "First User",
    }
    assert client.post("/api/v1/auth/register", json=payload).status_code == 201

    response = client.post("/api/v1/auth/register", json=payload)
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "conflict"


def test_wrong_password_and_missing_token(client):
    client.post(
        "/api/v1/auth/register",
        json={
            "email": "wrong@example.com",
            "password": "Customer123!",
            "full_name": "Wrong Password",
        },
    )

    response = client.post(
        "/api/v1/auth/login",
        json={"email": "wrong@example.com", "password": "not-the-password"},
    )
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "unauthorized"

    response = client.get("/api/v1/auth/me")
    assert response.status_code == 401

    response = client.get(
        "/api/v1/auth/me", headers={"Authorization": "Bearer not-a-jwt"}
    )
    assert response.status_code == 401


def test_short_password_is_rejected(client):
    response = client.post(
        "/api/v1/auth/register",
        json={
            "email": "short@example.com",
            "password": "short",
            "full_name": "Short Password",
        },
    )
    assert response.status_code == 422
