-- =====================================================================
-- ST0525 DBS CA1 - Stored procedures / functions for REVIEW
--
--   create_review  (procedure)  - add a review
--   update_review  (procedure)  - change the member's own review
--   delete_review  (procedure)  - delete the member's own review + its comments
--   get_reviews    (function)   - list all reviews written by a member
--
-- Procedures are used for actions that change data (called with CALL).
-- A function is used for get_reviews because it returns rows (SELECT).
--
-- All validation is done here. Errors are raised with a custom SQLSTATE
-- so the application can show the message and pick the right HTTP status:
--   U0400 = invalid input        U0403 = not allowed
--   U0404 = not found            U0409 = conflict (already exists)
-- =====================================================================

-- ---------------------------------------------------------------------
-- create_review
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE public.create_review(
    p_member_id   INTEGER,
    p_product_id  INTEGER,
    p_rating      INTEGER,
    p_review_text TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_review_text TEXT := TRIM(p_review_text);
BEGIN
    -- 1. The member and the product must exist
    IF p_member_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member not found.' USING ERRCODE = 'U0404';
    END IF;

    IF p_product_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.product WHERE id = p_product_id) THEN
        RAISE EXCEPTION 'Product not found.' USING ERRCODE = 'U0404';
    END IF;

    -- 2. Check the rating and the review text
    IF p_rating IS NULL OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Rating must be a whole number from 1 to 5.' USING ERRCODE = 'U0400';
    END IF;

    IF v_review_text IS NULL OR v_review_text = '' THEN
        RAISE EXCEPTION 'Review text cannot be empty.' USING ERRCODE = 'U0400';
    END IF;

    IF LENGTH(v_review_text) > 1000 THEN
        RAISE EXCEPTION 'Review text cannot be longer than 1000 characters.' USING ERRCODE = 'U0400';
    END IF;

    -- 3. The member must have ordered this product, and that order must be COMPLETED.
    --    A member can order the same product in many orders, so EXISTS is used:
    --    one completed order is enough.
    IF NOT EXISTS (
        SELECT 1
        FROM public.sale_order so
        JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
        WHERE so.member_id = p_member_id
          AND soi.product_id = p_product_id
          AND so.status = 'COMPLETED'
    ) THEN
        IF EXISTS (
            SELECT 1
            FROM public.sale_order so
            JOIN public.sale_order_item soi ON soi.sale_order_id = so.id
            WHERE so.member_id = p_member_id
              AND soi.product_id = p_product_id
        ) THEN
            RAISE EXCEPTION 'You can only review this product after your order is completed.'
                USING ERRCODE = 'U0403';
        ELSE
            RAISE EXCEPTION 'You can only review products that you have ordered.'
                USING ERRCODE = 'U0403';
        END IF;
    END IF;

    -- 4. Only one review per member per product
    IF EXISTS (SELECT 1 FROM public.review WHERE member_id = p_member_id AND product_id = p_product_id) THEN
        RAISE EXCEPTION 'You have already reviewed this product. Please update your existing review instead.'
            USING ERRCODE = 'U0409';
    END IF;

    INSERT INTO public.review (member_id, product_id, rating, review_text)
    VALUES (p_member_id, p_product_id, p_rating, v_review_text);

EXCEPTION
    -- Safety net: if two requests insert at the same moment, the UNIQUE
    -- constraint still blocks the second one. Show the same friendly message.
    WHEN unique_violation THEN
        RAISE EXCEPTION 'You have already reviewed this product. Please update your existing review instead.'
            USING ERRCODE = 'U0409';
END;
$$;

-- ---------------------------------------------------------------------
-- update_review
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE public.update_review(
    p_review_id   INTEGER,
    p_member_id   INTEGER,
    p_rating      INTEGER,
    p_review_text TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_owner_id    INTEGER;
    v_review_text TEXT := TRIM(p_review_text);
BEGIN
    -- 1. The review must exist
    SELECT member_id INTO v_owner_id FROM public.review WHERE id = p_review_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review not found.' USING ERRCODE = 'U0404';
    END IF;

    -- 2. Only the member who wrote the review can change it
    IF p_member_id IS NULL OR v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You can only update your own reviews.' USING ERRCODE = 'U0403';
    END IF;

    -- 3. Check the new rating and review text
    IF p_rating IS NULL OR p_rating NOT BETWEEN 1 AND 5 THEN
        RAISE EXCEPTION 'Rating must be a whole number from 1 to 5.' USING ERRCODE = 'U0400';
    END IF;

    IF v_review_text IS NULL OR v_review_text = '' THEN
        RAISE EXCEPTION 'Review text cannot be empty.' USING ERRCODE = 'U0400';
    END IF;

    IF LENGTH(v_review_text) > 1000 THEN
        RAISE EXCEPTION 'Review text cannot be longer than 1000 characters.' USING ERRCODE = 'U0400';
    END IF;

    UPDATE public.review
    SET rating      = p_rating,
        review_text = v_review_text,
        updated_at  = CURRENT_TIMESTAMP
    WHERE id = p_review_id;
END;
$$;

-- ---------------------------------------------------------------------
-- delete_review
-- Deleting a review also deletes every comment (and reply) on it.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE public.delete_review(
    p_review_id INTEGER,
    p_member_id INTEGER
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_owner_id INTEGER;
BEGIN
    -- 1. The review must exist
    SELECT member_id INTO v_owner_id FROM public.review WHERE id = p_review_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Review not found.' USING ERRCODE = 'U0404';
    END IF;

    -- 2. Only the member who wrote the review can delete it
    IF p_member_id IS NULL OR v_owner_id <> p_member_id THEN
        RAISE EXCEPTION 'You can only delete your own reviews.' USING ERRCODE = 'U0403';
    END IF;

    -- 3. Delete the comments first, then the review.
    --    (The foreign key on comment.review_id is also ON DELETE CASCADE,
    --     so comments can never be left behind without a review.)
    DELETE FROM public.comment WHERE review_id = p_review_id;
    DELETE FROM public.review  WHERE id = p_review_id;
END;
$$;

-- ---------------------------------------------------------------------
-- get_reviews
-- All reviews written by one member, newest update first.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_reviews(p_member_id INTEGER)
RETURNS TABLE (
    review_id     INTEGER,
    product_id    INTEGER,
    product_name  CHARACTER VARYING,
    rating        INTEGER,
    review_text   CHARACTER VARYING,
    created_at    TIMESTAMP WITHOUT TIME ZONE,
    updated_at    TIMESTAMP WITHOUT TIME ZONE,
    comment_count BIGINT
)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_member_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member not found.' USING ERRCODE = 'U0404';
    END IF;

    RETURN QUERY
    SELECT r.id,
           r.product_id,
           p.name,
           r.rating,
           r.review_text,
           r.created_at,
           r.updated_at,
           COUNT(c.id)                       -- comments that are not deleted
    FROM public.review r
    JOIN public.product p ON p.id = r.product_id
    LEFT JOIN public.comment c ON c.review_id = r.id AND c.deleted_at IS NULL
    WHERE r.member_id = p_member_id
    GROUP BY r.id, p.name
    ORDER BY r.updated_at DESC, r.id DESC;
END;
$$;
