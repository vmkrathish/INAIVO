import warnings

from sqlalchemy.exc import SAWarning

# The generated models contain a composite foreign key (order_items -> product_packaging_options); SQLAlchemy warns about overlapping relationships.
warnings.filterwarnings("ignore", message=r"relationship .* will copy column", category=SAWarning)

from .generated import *  # noqa: E402,F401,F403
