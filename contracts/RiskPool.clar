;; RiskPool - Decentralized Insurance Marketplace
;; Users pool STX to insure against Bitcoin volatility and smart contract risks

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INSUFFICIENT_FUNDS (err u101))
(define-constant ERR_POOL_NOT_FOUND (err u102))
(define-constant ERR_CLAIM_NOT_FOUND (err u103))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u104))
(define-constant ERR_INVALID_AMOUNT (err u105))
(define-constant ERR_POOL_INACTIVE (err u106))
(define-constant ERR_CLAIM_EXPIRED (err u107))
;; Added new error constants for input validation
(define-constant ERR_INVALID_INPUT (err u108))
(define-constant ERR_INVALID_RISK_TYPE (err u109))

;; Data Variables
(define-data-var next-pool-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var total-pools uint u0)
(define-data-var platform-fee uint u250) ;; 2.5% in basis points

;; Data Maps
(define-map pools
  { pool-id: uint }
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    risk-type: (string-ascii 20), ;; "btc-volatility" or "smart-contract"
    total-staked: uint,
    max-coverage: uint,
    premium-rate: uint, ;; basis points
    active: bool,
    creator: principal,
    created-at: uint
  }
)

(define-map user-stakes
  { pool-id: uint, user: principal }
  { amount: uint, staked-at: uint }
)

(define-map pool-participants
  { pool-id: uint }
  { participant-count: uint }
)

(define-map claims
  { claim-id: uint }
  {
    pool-id: uint,
    claimant: principal,
    amount: uint,
    evidence: (string-ascii 500),
    status: (string-ascii 20), ;; "pending", "approved", "rejected"
    submitted-at: uint,
    processed-at: (optional uint)
  }
)

(define-map user-pool-stakes
  { user: principal }
  { total-staked: uint, active-pools: uint }
)

;; Read-only functions
(define-read-only (get-pool (pool-id uint))
  (map-get? pools { pool-id: pool-id })
)

(define-read-only (get-user-stake (pool-id uint) (user principal))
  (map-get? user-stakes { pool-id: pool-id, user: user })
)

(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

(define-read-only (get-pool-participants (pool-id uint))
  (default-to { participant-count: u0 }
    (map-get? pool-participants { pool-id: pool-id }))
)

(define-read-only (get-user-total-stakes (user principal))
  (default-to { total-staked: u0, active-pools: u0 }
    (map-get? user-pool-stakes { user: user }))
)

(define-read-only (get-platform-stats)
  {
    total-pools: (var-get total-pools),
    next-pool-id: (var-get next-pool-id),
    next-claim-id: (var-get next-claim-id),
    platform-fee: (var-get platform-fee)
  }
)

;; Helper functions
(define-private (is-valid-string (input (string-ascii 500)))
  (> (len input) u0)
)

(define-private (is-valid-risk-type (risk-type (string-ascii 20)))
  (or (is-eq risk-type "btc-volatility") (is-eq risk-type "smart-contract"))
)

(define-private (is-valid-pool-id (pool-id uint))
  (and (> pool-id u0) (< pool-id (var-get next-pool-id)))
)

;; Public functions
(define-public (create-pool 
  (name (string-ascii 50))
  (description (string-ascii 200))
  (risk-type (string-ascii 20))
  (max-coverage uint)
  (premium-rate uint))
  (let
    (
      (pool-id (var-get next-pool-id))
    )
    ;; Added input validation for string parameters
    (asserts! (is-valid-string name) ERR_INVALID_INPUT)
    (asserts! (is-valid-string description) ERR_INVALID_INPUT)
    (asserts! (is-valid-risk-type risk-type) ERR_INVALID_RISK_TYPE)
    (asserts! (> max-coverage u0) ERR_INVALID_AMOUNT)
    (asserts! (<= premium-rate u10000) ERR_INVALID_AMOUNT) ;; Max 100%

    (map-set pools
      { pool-id: pool-id }
      {
        name: name,
        description: description,
        risk-type: risk-type,
        total-staked: u0,
        max-coverage: max-coverage,
        premium-rate: premium-rate,
        active: true,
        creator: tx-sender,
        created-at: block-height
      }
    )

    (var-set next-pool-id (+ pool-id u1))
    (var-set total-pools (+ (var-get total-pools) u1))

    (ok pool-id)
  )
)

(define-public (stake-to-pool (pool-id uint) (amount uint))
  (let
    (
      (pool (unwrap! (get-pool pool-id) ERR_POOL_NOT_FOUND))
      (current-stake (default-to { amount: u0, staked-at: u0 }
        (get-user-stake pool-id tx-sender)))
      (user-stats (get-user-total-stakes tx-sender))
    )
    (asserts! (get active pool) ERR_POOL_INACTIVE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)

    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))

    ;; Update pool total
    (map-set pools
      { pool-id: pool-id }
      (merge pool { total-staked: (+ (get total-staked pool) amount) })
    )

    ;; Update user stake
    (map-set user-stakes
      { pool-id: pool-id, user: tx-sender }
      {
        amount: (+ (get amount current-stake) amount),
        staked-at: block-height
      }
    )

    ;; Update participant count if new participant
    (if (is-eq (get amount current-stake) u0)
      (let
        (
          (participants (get-pool-participants pool-id))
        )
        (map-set pool-participants
          { pool-id: pool-id }
          { participant-count: (+ (get participant-count participants) u1) }
        )
        (map-set user-pool-stakes
          { user: tx-sender }
          {
            total-staked: (+ (get total-staked user-stats) amount),
            active-pools: (+ (get active-pools user-stats) u1)
          }
        )
      )
      (map-set user-pool-stakes
        { user: tx-sender }
        {
          total-staked: (+ (get total-staked user-stats) amount),
          active-pools: (get active-pools user-stats)
        }
      )
    )

    (ok true)
  )
)

(define-public (submit-claim 
  (pool-id uint)
  (amount uint)
  (evidence (string-ascii 500)))
  (let
    (
      (pool (unwrap! (get-pool pool-id) ERR_POOL_NOT_FOUND))
      (claim-id (var-get next-claim-id))
    )
    (asserts! (get active pool) ERR_POOL_INACTIVE)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (<= amount (get max-coverage pool)) ERR_INVALID_AMOUNT)
    ;; Added validation for evidence parameter
    (asserts! (is-valid-string evidence) ERR_INVALID_INPUT)

    (map-set claims
      { claim-id: claim-id }
      {
        pool-id: pool-id,
        claimant: tx-sender,
        amount: amount,
        evidence: evidence,
        status: "pending",
        submitted-at: block-height,
        processed-at: none
      }
    )

    (var-set next-claim-id (+ claim-id u1))

    (ok claim-id)
  )
)

(define-public (process-claim (claim-id uint) (approve bool))
  (let
    (
      (claim (unwrap! (get-claim claim-id) ERR_CLAIM_NOT_FOUND))
      (pool (unwrap! (get-pool (get pool-id claim)) ERR_POOL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status claim) "pending") ERR_CLAIM_ALREADY_PROCESSED)

    (if approve
      (begin
        ;; Calculate payout (deduct platform fee)
        (let
          (
            (fee-amount (/ (* (get amount claim) (var-get platform-fee)) u10000))
            (payout-amount (- (get amount claim) fee-amount))
          )
          ;; Transfer payout to claimant
          (try! (as-contract (stx-transfer? payout-amount tx-sender (get claimant claim))))

          ;; Transfer fee to contract owner
          (try! (as-contract (stx-transfer? fee-amount tx-sender CONTRACT_OWNER)))

          ;; Update pool total
          (map-set pools
            { pool-id: (get pool-id claim) }
            (merge pool { total-staked: (- (get total-staked pool) (get amount claim)) })
          )
        )

        (map-set claims
          { claim-id: claim-id }
          (merge claim {
            status: "approved",
            processed-at: (some block-height)
          })
        )
      )
      (map-set claims
        { claim-id: claim-id }
        (merge claim {
          status: "rejected",
          processed-at: (some block-height)
        })
      )
    )

    (ok true)
  )
)

(define-public (withdraw-stake (pool-id uint) (amount uint))
  (let
    (
      (pool (unwrap! (get-pool pool-id) ERR_POOL_NOT_FOUND))
      (user-stake (unwrap! (get-user-stake pool-id tx-sender) ERR_INSUFFICIENT_FUNDS))
    )
    (asserts! (>= (get amount user-stake) amount) ERR_INSUFFICIENT_FUNDS)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)

    ;; Transfer STX back to user
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))

    ;; Update user stake
    (map-set user-stakes
      { pool-id: pool-id, user: tx-sender }
      (merge user-stake { amount: (- (get amount user-stake) amount) })
    )

    ;; Update pool total
    (map-set pools
      { pool-id: pool-id }
      (merge pool { total-staked: (- (get total-staked pool) amount) })
    )

    ;; Update user total stakes
    (let
      (
        (user-stats (get-user-total-stakes tx-sender))
      )
      (map-set user-pool-stakes
        { user: tx-sender }
        (merge user-stats { total-staked: (- (get total-staked user-stats) amount) })
      )
    )

    (ok true)
  )
)

;; Admin functions
(define-public (toggle-pool-status (pool-id uint))
  (let
    (
      (pool (unwrap! (get-pool pool-id) ERR_POOL_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    ;; Added validation for pool-id parameter
    (asserts! (is-valid-pool-id pool-id) ERR_INVALID_INPUT)

    (map-set pools
      { pool-id: pool-id }
      (merge pool { active: (not (get active pool)) })
    )

    (ok true)
  )
)

(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= new-fee u1000) ERR_INVALID_AMOUNT) ;; Max 10%

    (var-set platform-fee new-fee)
    (ok true)
  )
)
