;; Charger Asset Registry
;; Register stations with power level, connector type, pricing, and availability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-data (err u103))
(define-constant err-unauthorized (err u104))

;; Data Variables
(define-data-var station-id-nonce uint u0)

;; Connector Types: 1=J1772, 2=CCS, 3=CHAdeMO, 4=Tesla
;; Power Levels: 1=Level1(1.4kW), 2=Level2(7-19kW), 3=DCFast(50-350kW)
;; Status: 1=Available, 2=In-Use, 3=Maintenance, 4=Offline

;; Data Maps
(define-map stations
  { station-id: uint }
  {
    owner: principal,
    location-lat: int,
    location-lon: int,
    power-level: uint,
    connector-type: uint,
    price-per-kwh: uint,
    status: uint,
    total-sessions: uint,
    created-at: uint,
    last-updated: uint
  }
)

(define-map station-owners
  { owner: principal, station-id: uint }
  { active: bool }
)

(define-map operator-permissions
  { operator: principal, station-id: uint }
  { can-update: bool }
)

;; Read-only functions
(define-read-only (get-station (station-id uint))
  (map-get? stations { station-id: station-id })
)

(define-read-only (get-station-status (station-id uint))
  (match (map-get? stations { station-id: station-id })
    station (ok (get status station))
    (err err-not-found)
  )
)

(define-read-only (get-station-price (station-id uint))
  (match (map-get? stations { station-id: station-id })
    station (ok (get price-per-kwh station))
    (err err-not-found)
  )
)

(define-read-only (is-station-available (station-id uint))
  (match (map-get? stations { station-id: station-id })
    station (ok (is-eq (get status station) u1))
    (err err-not-found)
  )
)

(define-read-only (get-station-owner (station-id uint))
  (match (map-get? stations { station-id: station-id })
    station (ok (get owner station))
    (err err-not-found)
  )
)

(define-read-only (get-current-station-id)
  (ok (var-get station-id-nonce))
)

(define-read-only (has-operator-permission (operator principal) (station-id uint))
  (default-to false (get can-update (map-get? operator-permissions { operator: operator, station-id: station-id })))
)

;; Private functions
(define-private (is-valid-power-level (level uint))
  (and (>= level u1) (<= level u3))
)

(define-private (is-valid-connector (connector uint))
  (and (>= connector u1) (<= connector u4))
)

(define-private (is-valid-status (status uint))
  (and (>= status u1) (<= status u4))
)

(define-private (is-station-owner-or-operator (station-id uint) (caller principal))
  (match (map-get? stations { station-id: station-id })
    station 
      (or 
        (is-eq (get owner station) caller)
        (has-operator-permission caller station-id)
      )
    false
  )
)

;; Public functions
(define-public (register-station 
    (location-lat int)
    (location-lon int)
    (power-level uint)
    (connector-type uint)
    (price-per-kwh uint)
  )
  (let
    (
      (new-station-id (+ (var-get station-id-nonce) u1))
    )
    (asserts! (is-valid-power-level power-level) err-invalid-data)
    (asserts! (is-valid-connector connector-type) err-invalid-data)
    (asserts! (> price-per-kwh u0) err-invalid-data)
    
    (map-set stations
      { station-id: new-station-id }
      {
        owner: tx-sender,
        location-lat: location-lat,
        location-lon: location-lon,
        power-level: power-level,
        connector-type: connector-type,
        price-per-kwh: price-per-kwh,
        status: u1,
        total-sessions: u0,
        created-at: stacks-block-height,
        last-updated: stacks-block-height
      }
    )
    
    (map-set station-owners
      { owner: tx-sender, station-id: new-station-id }
      { active: true }
    )
    
    (var-set station-id-nonce new-station-id)
    (ok new-station-id)
  )
)

(define-public (update-station-status (station-id uint) (new-status uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
    )
    (asserts! (is-station-owner-or-operator station-id tx-sender) err-unauthorized)
    (asserts! (is-valid-status new-status) err-invalid-data)
    
    (map-set stations
      { station-id: station-id }
      (merge station { 
        status: new-status,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

(define-public (update-pricing (station-id uint) (new-price uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
    )
    (asserts! (is-eq (get owner station) tx-sender) err-unauthorized)
    (asserts! (> new-price u0) err-invalid-data)
    
    (map-set stations
      { station-id: station-id }
      (merge station { 
        price-per-kwh: new-price,
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

(define-public (increment-session-count (station-id uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
    )
    (asserts! (is-station-owner-or-operator station-id tx-sender) err-unauthorized)
    
    (map-set stations
      { station-id: station-id }
      (merge station { 
        total-sessions: (+ (get total-sessions station) u1),
        last-updated: stacks-block-height
      })
    )
    (ok true)
  )
)

(define-public (grant-operator-permission (station-id uint) (operator principal))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
    )
    (asserts! (is-eq (get owner station) tx-sender) err-unauthorized)
    
    (map-set operator-permissions
      { operator: operator, station-id: station-id }
      { can-update: true }
    )
    (ok true)
  )
)

(define-public (revoke-operator-permission (station-id uint) (operator principal))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
    )
    (asserts! (is-eq (get owner station) tx-sender) err-unauthorized)
    
    (map-set operator-permissions
      { operator: operator, station-id: station-id }
      { can-update: false }
    )
    (ok true)
  )
)

(define-public (transfer-station-ownership (station-id uint) (new-owner principal))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-not-found))
    )
    (asserts! (is-eq (get owner station) tx-sender) err-unauthorized)
    
    (map-delete station-owners { owner: tx-sender, station-id: station-id })
    
    (map-set stations
      { station-id: station-id }
      (merge station { 
        owner: new-owner,
        last-updated: stacks-block-height
      })
    )
    
    (map-set station-owners
      { owner: new-owner, station-id: station-id }
      { active: true }
    )
    (ok true)
  )
)

;; title: charger-asset-registry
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

