-- =====================================================================
-- ST0525 DBS CA1 - New tables for the Review and Comment features
-- Run this file ONCE on the "ecommerce" database (after restoring it).
-- The 5 original tables (member, member_role, product, sale_order,
-- sale_order_item) are NOT changed.
-- =====================================================================

DROP TABLE IF EXISTS public.comment CASCADE;
DROP TABLE IF EXISTS public.review CASCADE;

-- ---------------------------------------------------------------------
-- review: one review written by one member for one product
-- ---------------------------------------------------------------------
CREATE TABLE public.review (
    id          SERIAL PRIMARY KEY,
    member_id   INTEGER NOT NULL,
    product_id  INTEGER NOT NULL,
    rating      INTEGER NOT NULL,
    review_text CHARACTER VARYING(1000) NOT NULL,
    created_at  TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at  TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT fk_review_member  FOREIGN KEY (member_id)  REFERENCES public.member(id),
    CONSTRAINT fk_review_product FOREIGN KEY (product_id) REFERENCES public.product(id),

    -- A member can only have ONE review per product (they update it instead)
    CONSTRAINT uq_review_member_product UNIQUE (member_id, product_id),

    -- Rating is 1 to 5 stars
    CONSTRAINT chk_review_rating CHECK (rating BETWEEN 1 AND 5),

    -- Review text cannot be blank or only spaces
    CONSTRAINT chk_review_text_not_blank CHECK (LENGTH(TRIM(review_text)) > 0)
);

-- Speeds up "list all reviews of this product" on the product page
CREATE INDEX idx_review_product_id ON public.review (product_id);

-- ---------------------------------------------------------------------
-- comment: a comment on a review, or a reply to another comment
--   parent_comment_id IS NULL      -> top-level comment on the review
--   parent_comment_id IS NOT NULL  -> reply to that comment (any depth)
-- ---------------------------------------------------------------------
CREATE TABLE public.comment (
    id                SERIAL PRIMARY KEY,
    review_id         INTEGER NOT NULL,
    member_id         INTEGER NOT NULL,
    parent_comment_id INTEGER,
    comment_text      CHARACTER VARYING(500) NOT NULL,
    created_at        TIMESTAMP WITHOUT TIME ZONE NOT NULL DEFAULT CURRENT_TIMESTAMP,
    deleted_at        TIMESTAMP WITHOUT TIME ZONE,          -- NULL = not deleted

    -- Each comment belongs to one review. Deleting the review deletes its comments.
    CONSTRAINT fk_comment_review FOREIGN KEY (review_id)
        REFERENCES public.review(id) ON DELETE CASCADE,

    CONSTRAINT fk_comment_member FOREIGN KEY (member_id) REFERENCES public.member(id),

    -- Needed so that (id, review_id) can be the target of the foreign key below
    CONSTRAINT uq_comment_id_review UNIQUE (id, review_id),

    -- Self-referencing FK: a reply must point to a comment ON THE SAME REVIEW.
    -- Deleting a comment row also deletes the replies under it.
    CONSTRAINT fk_comment_parent FOREIGN KEY (parent_comment_id, review_id)
        REFERENCES public.comment(id, review_id) ON DELETE CASCADE,

    -- A comment cannot be a reply to itself
    CONSTRAINT chk_comment_not_own_parent CHECK (parent_comment_id IS NULL OR parent_comment_id <> id),

    -- Comment text cannot be blank or only spaces
    CONSTRAINT chk_comment_text_not_blank CHECK (LENGTH(TRIM(comment_text)) > 0)
);

-- Speeds up "get all comments of this review" and "find replies of this comment"
CREATE INDEX idx_comment_review_id ON public.comment (review_id);
CREATE INDEX idx_comment_parent_id ON public.comment (parent_comment_id);
