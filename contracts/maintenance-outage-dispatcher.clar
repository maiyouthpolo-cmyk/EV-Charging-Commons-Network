;; Maintenance Outage Dispatcher
;; Auto-report broken chargers and schedule repairs based on uptime metrics

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-already-exists (err u302))
(define-constant err-invalid-data (err u303))
(define-constant err-unauthorized (err u304))
(define-constant err-invalid-status (err u305))

;; Priority Levels: 1=Low, 2=Medium, 3=High, 4=Critical
;; Outage Status: 1=Reported, 2=Acknowledged, 3=In-Progress, 4=Resolved, 5=Verified
;; Repair Type: 1=Software, 2=Hardware, 3=Electrical, 4=Connectivity, 5=Physical

;; Data Variables
(define-data-var outage-id-nonce uint u0)
(define-data-var total-outages-reported uint u0)
(define-data-var total-outages-resolved uint u0)

;; Data Maps
(define-map outage-reports
  { outage-id: uint }
  {
    station-id: uint,
    reporter: principal,
    repair-type: uint,
    priority: uint,
    status: uint,
    description: (string-ascii 256),
    reported-at: uint,
    acknowledged-at: uint,
    started-at: uint,
    resolved-at: uint,
    verified-at: uint,
    assigned-technician: (optional principal),
    estimated-downtime: uint,
    actual-downtime: uint
  }
)

(define-map station-outages
  { station-id: uint, outage-index: uint }
  { outage-id: uint }
)

(define-map station-outage-count
  { station-id: uint }
  { count: uint }
)

(define-map station-uptime-metrics
  { station-id: uint }
  {
    total-uptime: uint,
    total-downtime: uint,
    last-outage: uint,
    outage-count: uint,
    uptime-percentage: uint
  }
)

(define-map technician-assignments
  { technician: principal, assignment-index: uint }
  { outage-id: uint }
)

(define-map technician-stats
  { technician: principal }
  {
    total-assigned: uint,
    total-completed: uint,
    average-resolution-time: uint
  }
)

(define-map authorized-reporters
  { reporter: principal }
  { is-authorized: bool }
)

;; Read-only functions
(define-read-only (get-outage-report (outage-id uint))
  (map-get? outage-reports { outage-id: outage-id })
)

(define-read-only (get-outage-status (outage-id uint))
  (match (map-get? outage-reports { outage-id: outage-id })
    report (ok (get status report))
    (err err-not-found)
  )
)

(define-read-only (get-station-uptime-metrics (station-id uint))
  (map-get? station-uptime-metrics { station-id: station-id })
)

(define-read-only (get-station-outage-count (station-id uint))
  (default-to u0 (get count (map-get? station-outage-count { station-id: station-id })))
)

(define-read-only (get-technician-stats (technician principal))
  (map-get? technician-stats { technician: technician })
)

(define-read-only (is-authorized-reporter (reporter principal))
  (default-to false (get is-authorized (map-get? authorized-reporters { reporter: reporter })))
)

(define-read-only (get-total-outages-reported)
  (ok (var-get total-outages-reported))
)

(define-read-only (get-total-outages-resolved)
  (ok (var-get total-outages-resolved))
)

(define-read-only (get-current-outage-id)
  (ok (var-get outage-id-nonce))
)

;; Private functions
(define-private (is-valid-priority (priority uint))
  (and (>= priority u1) (<= priority u4))
)

(define-private (is-valid-status (status uint))
  (and (>= status u1) (<= status u5))
)

(define-private (is-valid-repair-type (repair-type uint))
  (and (>= repair-type u1) (<= repair-type u5))
)

(define-private (calculate-uptime-percentage (uptime uint) (downtime uint))
  (let
    (
      (total-time (+ uptime downtime))
    )
    (if (> total-time u0)
      (/ (* uptime u100) total-time)
      u100
    )
  )
)

;; Public functions
(define-public (report-outage
    (station-id uint)
    (repair-type uint)
    (priority uint)
    (description (string-ascii 256))
    (estimated-downtime uint)
  )
  (let
    (
      (new-outage-id (+ (var-get outage-id-nonce) u1))
      (station-count (get-station-outage-count station-id))
    )
    (asserts! (is-valid-repair-type repair-type) err-invalid-data)
    (asserts! (is-valid-priority priority) err-invalid-data)
    
    (map-set outage-reports
      { outage-id: new-outage-id }
      {
        station-id: station-id,
        reporter: tx-sender,
        repair-type: repair-type,
        priority: priority,
        status: u1,
        description: description,
        reported-at: stacks-block-height,
        acknowledged-at: u0,
        started-at: u0,
        resolved-at: u0,
        verified-at: u0,
        assigned-technician: none,
        estimated-downtime: estimated-downtime,
        actual-downtime: u0
      }
    )
    
    (map-set station-outages
      { station-id: station-id, outage-index: station-count }
      { outage-id: new-outage-id }
    )
    
    (map-set station-outage-count
      { station-id: station-id }
      { count: (+ station-count u1) }
    )
    
    (var-set outage-id-nonce new-outage-id)
    (var-set total-outages-reported (+ (var-get total-outages-reported) u1))
    
    (ok new-outage-id)
  )
)

(define-public (acknowledge-outage (outage-id uint))
  (let
    (
      (report (unwrap! (map-get? outage-reports { outage-id: outage-id }) err-not-found))
    )
    (asserts! (is-eq (get status report) u1) err-invalid-status)
    
    (map-set outage-reports
      { outage-id: outage-id }
      (merge report {
        status: u2,
        acknowledged-at: stacks-block-height
      })
    )
    (ok true)
  )
)

(define-public (assign-technician (outage-id uint) (technician principal))
  (let
    (
      (report (unwrap! (map-get? outage-reports { outage-id: outage-id }) err-not-found))
      (tech-stats (default-to 
        { total-assigned: u0, total-completed: u0, average-resolution-time: u0 }
        (map-get? technician-stats { technician: technician })
      ))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set outage-reports
      { outage-id: outage-id }
      (merge report {
        assigned-technician: (some technician)
      })
    )
    
    (map-set technician-assignments
      { technician: technician, assignment-index: (get total-assigned tech-stats) }
      { outage-id: outage-id }
    )
    
    (map-set technician-stats
      { technician: technician }
      (merge tech-stats {
        total-assigned: (+ (get total-assigned tech-stats) u1)
      })
    )
    (ok true)
  )
)

(define-public (start-repair (outage-id uint))
  (let
    (
      (report (unwrap! (map-get? outage-reports { outage-id: outage-id }) err-not-found))
    )
    (asserts! 
      (or 
        (is-eq tx-sender contract-owner)
        (is-eq (some tx-sender) (get assigned-technician report))
      )
      err-unauthorized
    )
    (asserts! (is-eq (get status report) u2) err-invalid-status)
    
    (map-set outage-reports
      { outage-id: outage-id }
      (merge report {
        status: u3,
        started-at: stacks-block-height
      })
    )
    (ok true)
  )
)

(define-public (resolve-outage (outage-id uint))
  (let
    (
      (report (unwrap! (map-get? outage-reports { outage-id: outage-id }) err-not-found))
      (actual-downtime (- stacks-block-height (get reported-at report)))
    )
    (asserts! 
      (or 
        (is-eq tx-sender contract-owner)
        (is-eq (some tx-sender) (get assigned-technician report))
      )
      err-unauthorized
    )
    (asserts! (is-eq (get status report) u3) err-invalid-status)
    
    (map-set outage-reports
      { outage-id: outage-id }
      (merge report {
        status: u4,
        resolved-at: stacks-block-height,
        actual-downtime: actual-downtime
      })
    )
    
    (var-set total-outages-resolved (+ (var-get total-outages-resolved) u1))
    
    (ok true)
  )
)

(define-public (verify-repair (outage-id uint))
  (let
    (
      (report (unwrap! (map-get? outage-reports { outage-id: outage-id }) err-not-found))
      (metrics (default-to
        { total-uptime: u0, total-downtime: u0, last-outage: u0, outage-count: u0, uptime-percentage: u100 }
        (map-get? station-uptime-metrics { station-id: (get station-id report) })
      ))
      (new-downtime (+ (get total-downtime metrics) (get actual-downtime report)))
    )
    (asserts! (is-eq (get status report) u4) err-invalid-status)
    
    (map-set outage-reports
      { outage-id: outage-id }
      (merge report {
        status: u5,
        verified-at: stacks-block-height
      })
    )
    
    (map-set station-uptime-metrics
      { station-id: (get station-id report) }
      (merge metrics {
        total-downtime: new-downtime,
        last-outage: stacks-block-height,
        outage-count: (+ (get outage-count metrics) u1),
        uptime-percentage: (calculate-uptime-percentage (get total-uptime metrics) new-downtime)
      })
    )
    
    (ok true)
  )
)

(define-public (authorize-reporter (reporter principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-reporters
      { reporter: reporter }
      { is-authorized: true }
    )
    (ok true)
  )
)

(define-public (revoke-reporter (reporter principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-reporters
      { reporter: reporter }
      { is-authorized: false }
    )
    (ok true)
  )
)

;; title: maintenance-outage-dispatcher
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

