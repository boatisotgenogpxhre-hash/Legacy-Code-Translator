;; git-archaeology-kit
;; Unearths meaning from commit lore and TODOs
;; A smart contract for tracking and analyzing code history, TODOs, and developer contributions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))

;; Data Variables
(define-data-var total-commits uint u0)
(define-data-var total-todos uint u0)
(define-data-var total-contributors uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map commits
    { commit-id: uint }
    {
        commit-hash: (string-ascii 40),
        author: principal,
        timestamp: uint,
        message: (string-utf8 256),
        files-changed: uint,
        lines-added: uint,
        lines-deleted: uint,
        is-archived: bool
    }
)

(define-map todos
    { todo-id: uint }
    {
        content: (string-utf8 500),
        author: principal,
        created-at: uint,
        priority: (string-ascii 10),
        status: (string-ascii 20),
        assigned-to: (optional principal),
        commit-ref: (optional uint)
    }
)

(define-map contributors
    { contributor: principal }
    {
        total-commits: uint,
        total-lines-added: uint,
        total-lines-deleted: uint,
        first-commit-date: uint,
        last-commit-date: uint,
        reputation-score: uint
    }
)

(define-map commit-tags
    { commit-id: uint, tag: (string-ascii 50) }
    { added-by: principal, added-at: uint }
)

(define-map todo-comments
    { todo-id: uint, comment-id: uint }
    {
        commenter: principal,
        content: (string-utf8 256),
        timestamp: uint
    }
)

;; Read-only functions

(define-read-only (get-commit (commit-id uint))
    (ok (map-get? commits { commit-id: commit-id }))
)

(define-read-only (get-todo (todo-id uint))
    (ok (map-get? todos { todo-id: todo-id }))
)

(define-read-only (get-contributor-stats (contributor principal))
    (ok (map-get? contributors { contributor: contributor }))
)

(define-read-only (get-total-commits)
    (ok (var-get total-commits))
)

(define-read-only (get-total-todos)
    (ok (var-get total-todos))
)

(define-read-only (get-total-contributors)
    (ok (var-get total-contributors))
)

(define-read-only (is-contract-paused)
    (ok (var-get contract-paused))
)

(define-read-only (get-commit-tag (commit-id uint) (tag (string-ascii 50)))
    (ok (map-get? commit-tags { commit-id: commit-id, tag: tag }))
)

(define-read-only (get-todo-comment (todo-id uint) (comment-id uint))
    (ok (map-get? todo-comments { todo-id: todo-id, comment-id: comment-id }))
)

;; Public functions

(define-public (record-commit 
    (commit-hash (string-ascii 40))
    (message (string-utf8 256))
    (files-changed uint)
    (lines-added uint)
    (lines-deleted uint))
    (let
        (
            (commit-id (+ (var-get total-commits) u1))
            (current-time stacks-block-height)
        )
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (> (len commit-hash) u0) err-invalid-input)
        (asserts! (> (len message) u0) err-invalid-input)
        
        ;; Store commit data
        (map-set commits
            { commit-id: commit-id }
            {
                commit-hash: commit-hash,
                author: tx-sender,
                timestamp: current-time,
                message: message,
                files-changed: files-changed,
                lines-added: lines-added,
                lines-deleted: lines-deleted,
                is-archived: false
            }
        )
        
        ;; Update contributor stats
        (match (map-get? contributors { contributor: tx-sender })
            existing-contributor
                (map-set contributors
                    { contributor: tx-sender }
                    {
                        total-commits: (+ (get total-commits existing-contributor) u1),
                        total-lines-added: (+ (get total-lines-added existing-contributor) lines-added),
                        total-lines-deleted: (+ (get total-lines-deleted existing-contributor) lines-deleted),
                        first-commit-date: (get first-commit-date existing-contributor),
                        last-commit-date: current-time,
                        reputation-score: (+ (get reputation-score existing-contributor) u10)
                    }
                )
            ;; New contributor
            (begin
                (map-set contributors
                    { contributor: tx-sender }
                    {
                        total-commits: u1,
                        total-lines-added: lines-added,
                        total-lines-deleted: lines-deleted,
                        first-commit-date: current-time,
                        last-commit-date: current-time,
                        reputation-score: u10
                    }
                )
                (var-set total-contributors (+ (var-get total-contributors) u1))
            )
        )
        
        (var-set total-commits commit-id)
        (ok commit-id)
    )
)

(define-public (create-todo
    (content (string-utf8 500))
    (priority (string-ascii 10))
    (assigned-to (optional principal)))
    (let
        (
            (todo-id (+ (var-get total-todos) u1))
            (current-time stacks-block-height)
        )
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (> (len content) u0) err-invalid-input)
        
        (map-set todos
            { todo-id: todo-id }
            {
                content: content,
                author: tx-sender,
                created-at: current-time,
                priority: priority,
                status: "open",
                assigned-to: assigned-to,
                commit-ref: none
            }
        )
        
        (var-set total-todos todo-id)
        (ok todo-id)
    )
)

(define-public (update-todo-status
    (todo-id uint)
    (new-status (string-ascii 20)))
    (let
        (
            (todo-data (unwrap! (map-get? todos { todo-id: todo-id }) err-not-found))
        )
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (or (is-eq tx-sender (get author todo-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set todos
            { todo-id: todo-id }
            (merge todo-data { status: new-status })
        )
        (ok true)
    )
)

(define-public (assign-todo
    (todo-id uint)
    (assignee principal))
    (let
        (
            (todo-data (unwrap! (map-get? todos { todo-id: todo-id }) err-not-found))
        )
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (or (is-eq tx-sender (get author todo-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set todos
            { todo-id: todo-id }
            (merge todo-data { assigned-to: (some assignee) })
        )
        (ok true)
    )
)

(define-public (add-commit-tag
    (commit-id uint)
    (tag (string-ascii 50)))
    (begin
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (is-some (map-get? commits { commit-id: commit-id })) err-not-found)
        (asserts! (> (len tag) u0) err-invalid-input)
        
        (map-set commit-tags
            { commit-id: commit-id, tag: tag }
            { added-by: tx-sender, added-at: stacks-block-height }
        )
        (ok true)
    )
)

(define-public (add-todo-comment
    (todo-id uint)
    (comment-id uint)
    (content (string-utf8 256)))
    (begin
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (is-some (map-get? todos { todo-id: todo-id })) err-not-found)
        (asserts! (> (len content) u0) err-invalid-input)
        
        (map-set todo-comments
            { todo-id: todo-id, comment-id: comment-id }
            {
                commenter: tx-sender,
                content: content,
                timestamp: stacks-block-height
            }
        )
        (ok true)
    )
)

(define-public (archive-commit (commit-id uint))
    (let
        (
            (commit-data (unwrap! (map-get? commits { commit-id: commit-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set commits
            { commit-id: commit-id }
            (merge commit-data { is-archived: true })
        )
        (ok true)
    )
)

(define-public (toggle-contract-pause)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set contract-paused (not (var-get contract-paused)))
        (ok (var-get contract-paused))
    )
)

(define-public (link-todo-to-commit
    (todo-id uint)
    (commit-id uint))
    (let
        (
            (todo-data (unwrap! (map-get? todos { todo-id: todo-id }) err-not-found))
        )
        (asserts! (not (var-get contract-paused)) (err u105))
        (asserts! (is-some (map-get? commits { commit-id: commit-id })) err-not-found)
        (asserts! (or (is-eq tx-sender (get author todo-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set todos
            { todo-id: todo-id }
            (merge todo-data { commit-ref: (some commit-id) })
        )
        (ok true)
    )
)

