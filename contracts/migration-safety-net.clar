;; migration-safety-net
;; Catches falling features during rewrites
;; A smart contract for managing feature flags, rollbacks, and safe migration strategies

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-checkpoint-locked (err u205))
(define-constant err-feature-disabled (err u206))

;; Data Variables
(define-data-var total-features uint u0)
(define-data-var total-checkpoints uint u0)
(define-data-var total-rollbacks uint u0)
(define-data-var migration-active bool false)
(define-data-var emergency-mode bool false)

;; Data Maps
(define-map features
    { feature-id: uint }
    {
        name: (string-ascii 100),
        description: (string-utf8 500),
        owner: principal,
        enabled: bool,
        version: (string-ascii 20),
        created-at: uint,
        last-modified: uint,
        rollback-count: uint
    }
)

(define-map feature-flags
    { feature-id: uint, environment: (string-ascii 20) }
    {
        enabled: bool,
        percentage: uint,
        updated-by: principal,
        updated-at: uint
    }
)

(define-map checkpoints
    { checkpoint-id: uint }
    {
        name: (string-ascii 100),
        description: (string-utf8 500),
        feature-id: uint,
        created-by: principal,
        created-at: uint,
        state-hash: (string-ascii 64),
        is-locked: bool,
        rollback-target: bool
    }
)

(define-map rollback-history
    { rollback-id: uint }
    {
        feature-id: uint,
        from-checkpoint: uint,
        to-checkpoint: uint,
        executed-by: principal,
        executed-at: uint,
        reason: (string-utf8 256),
        success: bool
    }
)

(define-map version-compatibility
    { from-version: (string-ascii 20), to-version: (string-ascii 20) }
    {
        compatible: bool,
        migration-path: (string-ascii 100),
        verified-by: principal,
        verified-at: uint
    }
)

(define-map feature-dependencies
    { feature-id: uint, depends-on: uint }
    { dependency-type: (string-ascii 50), required: bool }
)

;; Read-only functions

(define-read-only (get-feature (feature-id uint))
    (ok (map-get? features { feature-id: feature-id }))
)

(define-read-only (get-feature-flag (feature-id uint) (environment (string-ascii 20)))
    (ok (map-get? feature-flags { feature-id: feature-id, environment: environment }))
)

(define-read-only (get-checkpoint (checkpoint-id uint))
    (ok (map-get? checkpoints { checkpoint-id: checkpoint-id }))
)

(define-read-only (get-rollback (rollback-id uint))
    (ok (map-get? rollback-history { rollback-id: rollback-id }))
)

(define-read-only (get-version-compatibility (from-version (string-ascii 20)) (to-version (string-ascii 20)))
    (ok (map-get? version-compatibility { from-version: from-version, to-version: to-version }))
)

(define-read-only (get-feature-dependency (feature-id uint) (depends-on uint))
    (ok (map-get? feature-dependencies { feature-id: feature-id, depends-on: depends-on }))
)

(define-read-only (get-total-features)
    (ok (var-get total-features))
)

(define-read-only (get-total-checkpoints)
    (ok (var-get total-checkpoints))
)

(define-read-only (get-total-rollbacks)
    (ok (var-get total-rollbacks))
)

(define-read-only (is-migration-active)
    (ok (var-get migration-active))
)

(define-read-only (is-emergency-mode)
    (ok (var-get emergency-mode))
)

;; Public functions

(define-public (create-feature
    (name (string-ascii 100))
    (description (string-utf8 500))
    (version (string-ascii 20)))
    (let
        (
            (feature-id (+ (var-get total-features) u1))
            (current-time stacks-block-height)
        )
        (asserts! (not (var-get emergency-mode)) (err u207))
        (asserts! (> (len name) u0) err-invalid-input)
        (asserts! (> (len version) u0) err-invalid-input)
        
        (map-set features
            { feature-id: feature-id }
            {
                name: name,
                description: description,
                owner: tx-sender,
                enabled: false,
                version: version,
                created-at: current-time,
                last-modified: current-time,
                rollback-count: u0
            }
        )
        
        (var-set total-features feature-id)
        (ok feature-id)
    )
)

(define-public (toggle-feature
    (feature-id uint))
    (let
        (
            (feature-data (unwrap! (map-get? features { feature-id: feature-id }) err-not-found))
        )
        (asserts! (not (var-get emergency-mode)) (err u207))
        (asserts! (or (is-eq tx-sender (get owner feature-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set features
            { feature-id: feature-id }
            (merge feature-data 
                { 
                    enabled: (not (get enabled feature-data)),
                    last-modified: stacks-block-height
                }
            )
        )
        (ok true)
    )
)

(define-public (set-feature-flag
    (feature-id uint)
    (environment (string-ascii 20))
    (enabled bool)
    (percentage uint))
    (let
        (
            (feature-data (unwrap! (map-get? features { feature-id: feature-id }) err-not-found))
        )
        (asserts! (not (var-get emergency-mode)) (err u207))
        (asserts! (or (is-eq tx-sender (get owner feature-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        (asserts! (<= percentage u100) err-invalid-input)
        
        (map-set feature-flags
            { feature-id: feature-id, environment: environment }
            {
                enabled: enabled,
                percentage: percentage,
                updated-by: tx-sender,
                updated-at: stacks-block-height
            }
        )
        (ok true)
    )
)

(define-public (create-checkpoint
    (name (string-ascii 100))
    (description (string-utf8 500))
    (feature-id uint)
    (state-hash (string-ascii 64)))
    (let
        (
            (checkpoint-id (+ (var-get total-checkpoints) u1))
            (current-time stacks-block-height)
        )
        (asserts! (not (var-get emergency-mode)) (err u207))
        (asserts! (is-some (map-get? features { feature-id: feature-id })) err-not-found)
        (asserts! (> (len name) u0) err-invalid-input)
        (asserts! (> (len state-hash) u0) err-invalid-input)
        
        (map-set checkpoints
            { checkpoint-id: checkpoint-id }
            {
                name: name,
                description: description,
                feature-id: feature-id,
                created-by: tx-sender,
                created-at: current-time,
                state-hash: state-hash,
                is-locked: false,
                rollback-target: false
            }
        )
        
        (var-set total-checkpoints checkpoint-id)
        (ok checkpoint-id)
    )
)

(define-public (execute-rollback
    (feature-id uint)
    (from-checkpoint uint)
    (to-checkpoint uint)
    (reason (string-utf8 256)))
    (let
        (
            (rollback-id (+ (var-get total-rollbacks) u1))
            (feature-data (unwrap! (map-get? features { feature-id: feature-id }) err-not-found))
            (from-cp (unwrap! (map-get? checkpoints { checkpoint-id: from-checkpoint }) err-not-found))
            (to-cp (unwrap! (map-get? checkpoints { checkpoint-id: to-checkpoint }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender (get owner feature-data)) 
                     (is-eq tx-sender contract-owner)
                     (var-get emergency-mode)) err-unauthorized)
        (asserts! (not (get is-locked from-cp)) err-checkpoint-locked)
        
        ;; Record rollback
        (map-set rollback-history
            { rollback-id: rollback-id }
            {
                feature-id: feature-id,
                from-checkpoint: from-checkpoint,
                to-checkpoint: to-checkpoint,
                executed-by: tx-sender,
                executed-at: stacks-block-height,
                reason: reason,
                success: true
            }
        )
        
        ;; Update feature rollback count
        (map-set features
            { feature-id: feature-id }
            (merge feature-data 
                { 
                    rollback-count: (+ (get rollback-count feature-data) u1),
                    last-modified: stacks-block-height
                }
            )
        )
        
        (var-set total-rollbacks rollback-id)
        (ok rollback-id)
    )
)

(define-public (lock-checkpoint (checkpoint-id uint))
    (let
        (
            (checkpoint-data (unwrap! (map-get? checkpoints { checkpoint-id: checkpoint-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender (get created-by checkpoint-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set checkpoints
            { checkpoint-id: checkpoint-id }
            (merge checkpoint-data { is-locked: true })
        )
        (ok true)
    )
)

(define-public (set-version-compatibility
    (from-version (string-ascii 20))
    (to-version (string-ascii 20))
    (compatible bool)
    (migration-path (string-ascii 100)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> (len from-version) u0) err-invalid-input)
        (asserts! (> (len to-version) u0) err-invalid-input)
        
        (map-set version-compatibility
            { from-version: from-version, to-version: to-version }
            {
                compatible: compatible,
                migration-path: migration-path,
                verified-by: tx-sender,
                verified-at: stacks-block-height
            }
        )
        (ok true)
    )
)

(define-public (add-feature-dependency
    (feature-id uint)
    (depends-on uint)
    (dependency-type (string-ascii 50))
    (required bool))
    (let
        (
            (feature-data (unwrap! (map-get? features { feature-id: feature-id }) err-not-found))
        )
        (asserts! (is-some (map-get? features { feature-id: depends-on })) err-not-found)
        (asserts! (or (is-eq tx-sender (get owner feature-data)) 
                     (is-eq tx-sender contract-owner)) err-unauthorized)
        
        (map-set feature-dependencies
            { feature-id: feature-id, depends-on: depends-on }
            { dependency-type: dependency-type, required: required }
        )
        (ok true)
    )
)

(define-public (toggle-migration-mode)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set migration-active (not (var-get migration-active)))
        (ok (var-get migration-active))
    )
)

(define-public (toggle-emergency-mode)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set emergency-mode (not (var-get emergency-mode)))
        (ok (var-get emergency-mode))
    )
)

(define-public (set-rollback-target (checkpoint-id uint))
    (let
        (
            (checkpoint-data (unwrap! (map-get? checkpoints { checkpoint-id: checkpoint-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set checkpoints
            { checkpoint-id: checkpoint-id }
            (merge checkpoint-data { rollback-target: true })
        )
        (ok true)
    )
)

