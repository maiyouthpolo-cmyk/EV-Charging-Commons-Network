;; Energy Consumption Oracle
;; Track kWh delivered and renewable energy percentage from grid sources

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-data (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-session-active (err u205))
(define-constant err-session-ended (err u206))

;; Data Variables
(define-data-var session-id-nonce uint u0)
(define-data-var total-energy-delivered uint u0)
(define-data-var total-renewable-energy uint u0)

;; Data Maps
(define-map charging-sessions
  { session-id: uint }
  {
    station-id: uint,
    user: principal,
    start-time: uint,
    end-time: uint,
    kwh-delivered: uint,
    renewable-percentage: uint,
    grid-carbon-intensity: uint,
    peak-power-kw: uint,
    is-active: bool,
    payment-amount: uint
  }
)

(define-map station-sessions
  { station-id: uint, session-index: uint }
  { session-id: uint }
)

(define-map station-session-count
  { station-id: uint }
  { count: uint }
)

(define-map user-sessions
  { user: principal, session-index: uint }
  { session-id: uint }
)

(define-map user-session-count
  { user: principal }
  { count: uint }
)

(define-map daily-grid-data
  { date: uint }
  {
    renewable-percentage: uint,
    carbon-intensity: uint,
    peak-demand-hour: uint
  }
)

;; Read-only functions
(define-read-only (get-session (session-id uint))
  (map-get? charging-sessions { session-id: session-id })
)

(define-read-only (get-session-energy (session-id uint))
  (match (map-get? charging-sessions { session-id: session-id })
    session (ok (get kwh-delivered session))
    (err err-not-found)
  )
)

(define-read-only (get-session-renewable-percentage (session-id uint))
  (match (map-get? charging-sessions { session-id: session-id })
    session (ok (get renewable-percentage session))
    (err err-not-found)
  )
)

(define-read-only (is-session-active (session-id uint))
  (match (map-get? charging-sessions { session-id: session-id })
    session (ok (get is-active session))
    (err err-not-found)
  )
)

(define-read-only (get-total-energy-delivered)
  (ok (var-get total-energy-delivered))
)

(define-read-only (get-total-renewable-energy)
  (ok (var-get total-renewable-energy))
)

(define-read-only (get-renewable-energy-percentage)
  (let
    (
      (total (var-get total-energy-delivered))
      (renewable (var-get total-renewable-energy))
    )
    (if (> total u0)
      (ok (/ (* renewable u100) total))
      (ok u0)
    )
  )
)

(define-read-only (get-station-session-count (station-id uint))
  (default-to u0 (get count (map-get? station-session-count { station-id: station-id })))
)

(define-read-only (get-user-session-count (user principal))
  (default-to u0 (get count (map-get? user-session-count { user: user })))
)

(define-read-only (get-daily-grid-data (date uint))
  (map-get? daily-grid-data { date: date })
)

(define-read-only (get-current-session-id)
  (ok (var-get session-id-nonce))
)

;; Private functions
(define-private (is-valid-percentage (percentage uint))
  (<= percentage u100)
)

(define-private (calculate-renewable-energy (kwh uint) (percentage uint))
  (/ (* kwh percentage) u100)
)

;; Public functions
(define-public (start-charging-session
    (station-id uint)
    (renewable-percentage uint)
    (grid-carbon-intensity uint)
  )
  (let
    (
      (new-session-id (+ (var-get session-id-nonce) u1))
      (station-count (get-station-session-count station-id))
      (user-count (get-user-session-count tx-sender))
    )
    (asserts! (is-valid-percentage renewable-percentage) err-invalid-data)
    
    (map-set charging-sessions
      { session-id: new-session-id }
      {
        station-id: station-id,
        user: tx-sender,
        start-time: stacks-block-height,
        end-time: u0,
        kwh-delivered: u0,
        renewable-percentage: renewable-percentage,
        grid-carbon-intensity: grid-carbon-intensity,
        peak-power-kw: u0,
        is-active: true,
        payment-amount: u0
      }
    )
    
    (map-set station-sessions
      { station-id: station-id, session-index: station-count }
      { session-id: new-session-id }
    )
    
    (map-set station-session-count
      { station-id: station-id }
      { count: (+ station-count u1) }
    )
    
    (map-set user-sessions
      { user: tx-sender, session-index: user-count }
      { session-id: new-session-id }
    )
    
    (map-set user-session-count
      { user: tx-sender }
      { count: (+ user-count u1) }
    )
    
    (var-set session-id-nonce new-session-id)
    (ok new-session-id)
  )
)

(define-public (end-charging-session
    (session-id uint)
    (kwh-delivered uint)
    (peak-power-kw uint)
    (payment-amount uint)
  )
  (let
    (
      (session (unwrap! (map-get? charging-sessions { session-id: session-id }) err-not-found))
      (renewable-kwh (calculate-renewable-energy kwh-delivered (get renewable-percentage session)))
    )
    (asserts! (is-eq (get user session) tx-sender) err-unauthorized)
    (asserts! (get is-active session) err-session-ended)
    (asserts! (> kwh-delivered u0) err-invalid-data)
    
    (map-set charging-sessions
      { session-id: session-id }
      (merge session {
        end-time: stacks-block-height,
        kwh-delivered: kwh-delivered,
        peak-power-kw: peak-power-kw,
        is-active: false,
        payment-amount: payment-amount
      })
    )
    
    (var-set total-energy-delivered (+ (var-get total-energy-delivered) kwh-delivered))
    (var-set total-renewable-energy (+ (var-get total-renewable-energy) renewable-kwh))
    
    (ok true)
  )
)

(define-public (update-session-energy
    (session-id uint)
    (additional-kwh uint)
  )
  (let
    (
      (session (unwrap! (map-get? charging-sessions { session-id: session-id }) err-not-found))
      (new-total (+ (get kwh-delivered session) additional-kwh))
      (renewable-kwh (calculate-renewable-energy additional-kwh (get renewable-percentage session)))
    )
    (asserts! (is-eq (get user session) tx-sender) err-unauthorized)
    (asserts! (get is-active session) err-session-ended)
    
    (map-set charging-sessions
      { session-id: session-id }
      (merge session {
        kwh-delivered: new-total
      })
    )
    
    (var-set total-energy-delivered (+ (var-get total-energy-delivered) additional-kwh))
    (var-set total-renewable-energy (+ (var-get total-renewable-energy) renewable-kwh))
    
    (ok true)
  )
)

(define-public (record-daily-grid-data
    (date uint)
    (renewable-percentage uint)
    (carbon-intensity uint)
    (peak-demand-hour uint)
  )
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-percentage renewable-percentage) err-invalid-data)
    (asserts! (< peak-demand-hour u24) err-invalid-data)
    
    (map-set daily-grid-data
      { date: date }
      {
        renewable-percentage: renewable-percentage,
        carbon-intensity: carbon-intensity,
        peak-demand-hour: peak-demand-hour
      }
    )
    (ok true)
  )
)

(define-public (cancel-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? charging-sessions { session-id: session-id }) err-not-found))
    )
    (asserts! (is-eq (get user session) tx-sender) err-unauthorized)
    (asserts! (get is-active session) err-session-ended)
    (asserts! (is-eq (get kwh-delivered session) u0) err-invalid-data)
    
    (map-set charging-sessions
      { session-id: session-id }
      (merge session {
        end-time: stacks-block-height,
        is-active: false
      })
    )
    (ok true)
  )
)

;; title: energy-consumption-oracle
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

