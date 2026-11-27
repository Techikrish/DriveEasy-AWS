from uuid import uuid4


def test_health(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_ready_checks_database_and_storage(client):
    response = client.get("/ready")
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["status"] == "ready"
    assert body["checks"] == {"database": "ok", "storage": "ok"}


def test_version(client):
    response = client.get("/version")
    assert response.status_code == 200
    assert response.json()["environment"] == "test"


def test_request_id_is_returned(client):
    response = client.get("/health")
    assert response.headers["X-Request-ID"]
    assert response.headers["X-Request-ID"] != "-"


def test_validation_errors_use_the_api_error_shape(client):
    response = client.post(
        "/api/v1/auth/login", json={"email": "not-an-email", "password": "x"}
    )
    assert response.status_code == 422
    error = response.json()["error"]
    assert error["code"] == "validation_error"
    assert error["request_id"]
    assert error["details"][0]["loc"] == ["body", "email"]


def test_unknown_car_returns_a_structured_404(client):
    response = client.get(f"/api/v1/cars/{uuid4()}")
    assert response.status_code == 404
    assert response.json()["error"]["code"] == "not_found"
