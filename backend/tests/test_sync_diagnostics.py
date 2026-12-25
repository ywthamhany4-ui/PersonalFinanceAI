import json
import logging

from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient
from sqlalchemy.exc import IntegrityError, OperationalError

from app.core.sync_diagnostics import SyncDiagnosticsMiddleware


def make_app():
    app = FastAPI()
    app.add_middleware(SyncDiagnosticsMiddleware)

    @app.post('/api/v1/transactions')
    def create():
        return {'ok': True}

    @app.patch('/api/v1/budgets/{item_id}')
    def update(item_id: int):
        if item_id == 1:
            raise IntegrityError('private SQL', {'private': 'parameter'}, Exception('private detail'))
        if item_id == 2:
            raise OperationalError('private SQL', {'private': 'parameter'}, Exception('private detail'))
        raise HTTPException(409, 'private detail')

    return app


def events(caplog):
    return [json.loads(record.getMessage()) for record in caplog.records
            if record.name == 'uvicorn.error' and record.getMessage().startswith('{')]


def test_correlated_success_and_sanitized_database_failures(caplog):
    client = TestClient(make_app())
    headers = {'X-Sync-Correlation-ID': 'a' * 32}
    with caplog.at_level(logging.INFO, logger='uvicorn.error'):
        assert client.post('/api/v1/transactions', headers=headers).status_code == 200
        assert client.patch('/api/v1/budgets/1', headers=headers).status_code == 500
        assert client.patch('/api/v1/budgets/2', headers=headers).status_code == 500
        assert client.patch('/api/v1/budgets/3', headers=headers).status_code == 409
    records = events(caplog)
    assert [r['status'] for r in records] == [200, 500, 500, 409]
    assert all(r['correlation_id'] == 'a' * 32 for r in records)
    assert [r['database_category'] for r in records] == [None, 'integrity', 'operational', None]
    assert records[1]['route'] == '/api/v1/budgets/{id}'
    assert 'private' not in json.dumps(records)


def test_uncorrelated_or_invalid_headers_do_not_enable_diagnostics(caplog):
    client = TestClient(make_app())
    with caplog.at_level(logging.INFO, logger='uvicorn.error'):
        assert client.post('/api/v1/transactions').status_code == 200
        assert client.post('/api/v1/transactions', headers={
            'X-Sync-Correlation-ID': 'private value'
        }).status_code == 200
    assert events(caplog) == []
