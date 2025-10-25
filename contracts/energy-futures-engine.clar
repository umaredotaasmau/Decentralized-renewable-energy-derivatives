;; energy-futures-engine
;; Creates energy derivative contracts, tracks production via smart meters, settles contracts based on actual output, and manages collateral

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-collateral (err u104))
(define-constant err-contract-expired (err u105))
(define-constant err-already-settled (err u106))
(define-constant err-not-expired (err u107))
(define-constant err-invalid-production (err u108))

;; Data Variables
(define-data-var contract-nonce uint u0)
(define-data-var total-contracts-created uint u0)
(define-data-var total-settled-value uint u0)

;; Data Maps
(define-map futures-contracts
  uint
  {
    producer: principal,
    buyer: principal,
    expected-output: uint,
    strike-price: uint,
    start-block: uint,
    end-block: uint,
    collateral-amount: uint,
    actual-output: uint,
    settlement-value: uint,
    is-settled: bool,
    created-at: uint
  }
)

(define-map production-records
  { contract-id: uint, period: uint }
  {
    output: uint,
    recorded-at: uint,
    verified-by: principal
  }
)

(define-map collateral-balances
  { contract-id: uint, party: principal }
  uint
)

(define-map participant-contracts
  { participant: principal, index: uint }
  uint
)

(define-map participant-contract-count
  principal
  uint
)

;; Read-only Functions
(define-read-only (get-contract (contract-id uint))
  (map-get? futures-contracts contract-id)
)

(define-read-only (get-production-record (contract-id uint) (period uint))
  (map-get? production-records { contract-id: contract-id, period: period })
)

(define-read-only (get-collateral-balance (contract-id uint) (party principal))
  (default-to u0 (map-get? collateral-balances { contract-id: contract-id, party: party }))
)

(define-read-only (get-participant-contract-count (participant principal))
  (default-to u0 (map-get? participant-contract-count participant))
)

(define-read-only (get-total-contracts)
  (var-get total-contracts-created)
)

;; Public Functions
(define-public (create-futures-contract
  (buyer principal)
  (expected-output uint)
  (strike-price uint)
  (duration uint)
  (collateral-amount uint)
)
  (let
    (
      (contract-id (+ (var-get contract-nonce) u1))
      (producer tx-sender)
    )
    (asserts! (> expected-output u0) err-invalid-amount)
    (asserts! (> strike-price u0) err-invalid-amount)
    (asserts! (> collateral-amount u0) err-insufficient-collateral)
    
    (map-set futures-contracts contract-id {
      producer: producer,
      buyer: buyer,
      expected-output: expected-output,
      strike-price: strike-price,
      start-block: stacks-block-height,
      end-block: (+ stacks-block-height duration),
      collateral-amount: collateral-amount,
      actual-output: u0,
      settlement-value: u0,
      is-settled: false,
      created-at: stacks-block-height
    })
    
    (map-set collateral-balances
      { contract-id: contract-id, party: producer }
      collateral-amount
    )
    
    (let
      ((count (default-to u0 (map-get? participant-contract-count producer))))
      (map-set participant-contracts { participant: producer, index: count } contract-id)
      (map-set participant-contract-count producer (+ count u1))
    )
    
    (var-set contract-nonce contract-id)
    (var-set total-contracts-created (+ (var-get total-contracts-created) u1))
    
    (ok contract-id)
  )
)

(define-public (record-production
  (contract-id uint)
  (period uint)
  (output uint)
)
  (let
    (
      (contract (unwrap! (map-get? futures-contracts contract-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get producer contract)) err-unauthorized)
    (asserts! (not (get is-settled contract)) err-already-settled)
    
    (map-set production-records
      { contract-id: contract-id, period: period }
      {
        output: output,
        recorded-at: stacks-block-height,
        verified-by: tx-sender
      }
    )
    
    (ok true)
  )
)

(define-public (settle-contract (contract-id uint) (final-output uint) (market-price uint))
  (let
    (
      (contract (unwrap! (map-get? futures-contracts contract-id) err-not-found))
      (expected (get expected-output contract))
      (strike (get strike-price contract))
      (settlement-val (if (>= final-output expected)
                         (* expected strike)
                         (* final-output strike)))
    )
    (asserts! (>= stacks-block-height (get end-block contract)) err-not-expired)
    (asserts! (not (get is-settled contract)) err-already-settled)
    (asserts! (or (is-eq tx-sender (get producer contract))
                  (is-eq tx-sender (get buyer contract))) err-unauthorized)
    
    (map-set futures-contracts contract-id
      (merge contract {
        actual-output: final-output,
        settlement-value: settlement-val,
        is-settled: true
      })
    )
    
    (var-set total-settled-value (+ (var-get total-settled-value) settlement-val))
    
    (ok settlement-val)
  )
)

(define-public (withdraw-collateral (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? futures-contracts contract-id) err-not-found))
      (balance (get-collateral-balance contract-id tx-sender))
    )
    (asserts! (get is-settled contract) err-not-expired)
    (asserts! (> balance u0) err-insufficient-collateral)
    
    (map-set collateral-balances
      { contract-id: contract-id, party: tx-sender }
      u0
    )
    
    (ok balance)
  )
)
