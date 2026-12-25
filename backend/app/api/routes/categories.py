from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from app.core.auth_boundary import get_current_user
from app.database.session import get_db
from app.models import Budget, Category, Transaction, User
from app.schemas.category import CategoryCreate, CategoryRead, CategoryUpdate

router = APIRouter(prefix="/categories", tags=["Categories"])


@router.get("", response_model=list[CategoryRead])
def list_categories(db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    return list(db.scalars(select(Category).where((Category.user_id == user.id) | (Category.user_id.is_(None))).order_by(Category.type, Category.name)).all())


def _owned_category(db: Session, user: User, category_id: int) -> Category:
    item = db.scalar(select(Category).where(
        Category.id == category_id, Category.user_id == user.id
    ).with_for_update())
    if item is None:
        raise HTTPException(status_code=404, detail="Editable category not found")
    return item


def _save(db: Session, item: Category) -> Category:
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Category already exists")
    db.refresh(item)
    return item


@router.post("", response_model=CategoryRead, status_code=status.HTTP_201_CREATED)
def create_category(payload: CategoryCreate, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = Category(**payload.model_dump(), user_id=user.id)
    db.add(item)
    return _save(db, item)


@router.patch("/{category_id}", response_model=CategoryRead)
def update_category(category_id: int, payload: CategoryUpdate, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = _owned_category(db, user, category_id)
    item.name = payload.name
    return _save(db, item)


@router.delete("/{category_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_category(category_id: int, db: Session = Depends(get_db), user: User = Depends(get_current_user)):
    item = _owned_category(db, user, category_id)
    for model in (Transaction, Budget):
        if db.scalar(select(model.id).where(model.category_id == category_id).limit(1)) is not None:
            raise HTTPException(status_code=409, detail="Category is referenced by transactions or budgets")
    db.delete(item)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise HTTPException(status_code=409, detail="Category is still referenced")
    return Response(status_code=status.HTTP_204_NO_CONTENT)
