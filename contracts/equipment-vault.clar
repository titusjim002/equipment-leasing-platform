;; Equipment Leasing Platform Smart Contract
;; A crypto-backed equipment rental system with GPS tracking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-equipment-unavailable (err u105))
(define-constant err-rental-active (err u106))
(define-constant err-rental-not-active (err u107))
(define-constant err-invalid-duration (err u108))
(define-constant err-insufficient-deposit (err u109))
(define-constant err-already-returned (err u110))
(define-constant err-not-overdue (err u111))
(define-constant err-invalid-gps (err u112))
(define-constant err-transfer-failed (err u113))

;; Rental duration multipliers
(define-constant duration-hourly u1)
(define-constant duration-daily u24)
(define-constant duration-weekly u168)

;; Penalty rates (percentage)
(define-constant late-penalty-rate u15)
(define-constant damage-penalty-rate u50)

;; Data Variables
(define-data-var equipment-id-nonce uint u0)
(define-data-var rental-id-nonce uint u0)
(define-data-var platform-fee-percentage uint u5)
(define-data-var total-equipment-count uint u0)
(define-data-var total-rentals-count uint u0)
(define-data-var total-deposits-locked uint u0)

;; Equipment Data Structure
(define-map equipment
  { equipment-id: uint }
  {
    owner: principal,
    name: (string-ascii 100),
    category: (string-ascii 50),
    description: (string-ascii 500),
    hourly-rate: uint,
    daily-rate: uint,
    weekly-rate: uint,
    deposit-required: uint,
    gps-latitude: int,
    gps-longitude: int,
    is-available: bool,
    is-active: bool,
    total-rentals: uint,
    total-revenue: uint,
    created-at: uint
  }
)

;; Rental Agreement Structure
(define-map rentals
  { rental-id: uint }
  {
    equipment-id: uint,
    renter: principal,
    owner: principal,
    rental-rate: uint,
    duration-hours: uint,
    deposit-amount: uint,
    start-time: uint,
    end-time: uint,
    pickup-latitude: int,
    pickup-longitude: int,
    return-latitude: int,
    return-longitude: int,
    is-active: bool,
    is-completed: bool,
    is-overdue: bool,
    damage-claimed: bool,
    penalty-amount: uint,
    returned-at: uint
  }
)

;; Active Rentals by Renter
(define-map renter-active-rentals
  { renter: principal }
  { rental-ids: (list 50 uint) }
)

;; Active Rentals by Equipment
(define-map equipment-active-rental
  { equipment-id: uint }
  { rental-id: uint }
)

;; Deposit Vault
(define-map deposit-vault
  { rental-id: uint }
  { 
    amount: uint,
    locked-at: uint,
    is-locked: bool
  }
)

;; GPS Location History
(define-map location-logs
  { rental-id: uint, checkpoint: uint }
  {
    latitude: int,
    longitude: int,
    timestamp: uint,
    log-type: (string-ascii 20)
  }
)

;; Equipment Owner Profiles
(define-map owner-profiles
  { owner: principal }
  {
    total-equipment: uint,
    total-earnings: uint,
    active-listings: uint,
    reputation-score: uint
  }
)

;; Renter Profiles
(define-map renter-profiles
  { renter: principal }
  {
    total-rentals: uint,
    total-spent: uint,
    active-rentals: uint,
    violations: uint
  }
)

;; Read-Only Functions

(define-read-only (get-equipment (equipment-id uint))
  (map-get? equipment { equipment-id: equipment-id })
)

(define-read-only (get-rental (rental-id uint))
  (map-get? rentals { rental-id: rental-id })
)

(define-read-only (get-deposit-info (rental-id uint))
  (map-get? deposit-vault { rental-id: rental-id })
)

(define-read-only (get-equipment-active-rental (equipment-id uint))
  (map-get? equipment-active-rental { equipment-id: equipment-id })
)

(define-read-only (get-owner-profile (owner principal))
  (map-get? owner-profiles { owner: owner })
)

(define-read-only (get-renter-profile (renter principal))
  (map-get? renter-profiles { renter: renter })
)

(define-read-only (get-location-log (rental-id uint) (checkpoint uint))
  (map-get? location-logs { rental-id: rental-id, checkpoint: checkpoint })
)

(define-read-only (get-platform-stats)
  (ok {
    total-equipment: (var-get total-equipment-count),
    total-rentals: (var-get total-rentals-count),
    total-deposits-locked: (var-get total-deposits-locked),
    platform-fee: (var-get platform-fee-percentage)
  })
)

(define-read-only (calculate-rental-cost (hourly-rate uint) (daily-rate uint) (weekly-rate uint) (hours uint))
  (if (>= hours duration-weekly)
    (ok (* (/ hours duration-weekly) weekly-rate))
    (if (>= hours duration-daily)
      (ok (* (/ hours duration-daily) daily-rate))
      (ok (* hours hourly-rate))
    )
  )
)

(define-read-only (is-rental-overdue (rental-id uint) (current-height uint))
  (match (map-get? rentals { rental-id: rental-id })
    rental-data
      (ok (and 
        (get is-active rental-data)
        (> current-height (get end-time rental-data))
      ))
    (err err-not-found)
  )
)

;; Private Helper Functions

(define-private (calculate-penalty (deposit-amount uint) (penalty-rate uint))
  (/ (* deposit-amount penalty-rate) u100)
)

(define-private (update-owner-profile (owner principal) (earnings uint) (equipment-delta int))
  (let
    (
      (current-profile (default-to 
        { total-equipment: u0, total-earnings: u0, active-listings: u0, reputation-score: u100 }
        (map-get? owner-profiles { owner: owner })
      ))
    )
    (map-set owner-profiles
      { owner: owner }
      {
        total-equipment: (if (>= equipment-delta 0)
          (+ (get total-equipment current-profile) (to-uint equipment-delta))
          (- (get total-equipment current-profile) (to-uint (* equipment-delta -1)))
        ),
        total-earnings: (+ (get total-earnings current-profile) earnings),
        active-listings: (get active-listings current-profile),
        reputation-score: (get reputation-score current-profile)
      }
    )
  )
)

(define-private (update-renter-profile (renter principal) (spent uint) (rental-delta int) (violation-delta int))
  (let
    (
      (current-profile (default-to 
        { total-rentals: u0, total-spent: u0, active-rentals: u0, violations: u0 }
        (map-get? renter-profiles { renter: renter })
      ))
    )
    (map-set renter-profiles
      { renter: renter }
      {
        total-rentals: (if (>= rental-delta 0)
          (+ (get total-rentals current-profile) (to-uint rental-delta))
          (get total-rentals current-profile)
        ),
        total-spent: (+ (get total-spent current-profile) spent),
        active-rentals: (if (>= rental-delta 0)
          (+ (get active-rentals current-profile) (to-uint rental-delta))
          (- (get active-rentals current-profile) (to-uint (* rental-delta -1)))
        ),
        violations: (if (>= violation-delta 0)
          (+ (get violations current-profile) (to-uint violation-delta))
          (get violations current-profile)
        )
      }
    )
  )
)

;; Public Functions

(define-public (register-equipment 
  (name (string-ascii 100))
  (category (string-ascii 50))
  (description (string-ascii 500))
  (hourly-rate uint)
  (daily-rate uint)
  (weekly-rate uint)
  (deposit-required uint)
  (gps-latitude int)
  (gps-longitude int)
)
  (let
    (
      (new-equipment-id (+ (var-get equipment-id-nonce) u1))
    )
    (asserts! (> hourly-rate u0) err-invalid-amount)
    (asserts! (> daily-rate u0) err-invalid-amount)
    (asserts! (> weekly-rate u0) err-invalid-amount)
    (asserts! (> deposit-required u0) err-invalid-amount)
    (asserts! (and (>= gps-latitude -90000000) (<= gps-latitude 90000000)) err-invalid-gps)
    (asserts! (and (>= gps-longitude -180000000) (<= gps-longitude 180000000)) err-invalid-gps)
    
    (map-set equipment
      { equipment-id: new-equipment-id }
      {
        owner: tx-sender,
        name: name,
        category: category,
        description: description,
        hourly-rate: hourly-rate,
        daily-rate: daily-rate,
        weekly-rate: weekly-rate,
        deposit-required: deposit-required,
        gps-latitude: gps-latitude,
        gps-longitude: gps-longitude,
        is-available: true,
        is-active: true,
        total-rentals: u0,
        total-revenue: u0,
        created-at: burn-block-height
      }
    )
    
    (var-set equipment-id-nonce new-equipment-id)
    (var-set total-equipment-count (+ (var-get total-equipment-count) u1))
    (update-owner-profile tx-sender u0 1)
    
    (ok new-equipment-id)
  )
)

(define-public (update-equipment-availability (equipment-id uint) (is-available bool))
  (let
    (
      (equipment-data (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner equipment-data)) err-unauthorized)
    (asserts! (is-none (map-get? equipment-active-rental { equipment-id: equipment-id })) err-rental-active)
    
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equipment-data { is-available: is-available })
    )
    
    (ok true)
  )
)

(define-public (initiate-rental (equipment-id uint) (duration-hours uint) (pickup-latitude int) (pickup-longitude int))
  (let
    (
      (equipment-data (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-not-found))
      (new-rental-id (+ (var-get rental-id-nonce) u1))
      (rental-cost (unwrap! (calculate-rental-cost 
        (get hourly-rate equipment-data)
        (get daily-rate equipment-data)
        (get weekly-rate equipment-data)
        duration-hours
      ) err-invalid-duration))
      (deposit-amount (get deposit-required equipment-data))
      (total-payment (+ rental-cost deposit-amount))
    )
    (asserts! (get is-available equipment-data) err-equipment-unavailable)
    (asserts! (get is-active equipment-data) err-equipment-unavailable)
    (asserts! (> duration-hours u0) err-invalid-duration)
    (asserts! (is-none (map-get? equipment-active-rental { equipment-id: equipment-id })) err-rental-active)
    (asserts! (and (>= pickup-latitude -90000000) (<= pickup-latitude 90000000)) err-invalid-gps)
    (asserts! (and (>= pickup-longitude -180000000) (<= pickup-longitude 180000000)) err-invalid-gps)
    
    ;; Transfer rental payment to owner and deposit to contract
    (unwrap! (stx-transfer? rental-cost tx-sender (get owner equipment-data)) err-transfer-failed)
    (unwrap! (stx-transfer? deposit-amount tx-sender (as-contract tx-sender)) err-transfer-failed)
    
    ;; Create rental record
    (map-set rentals
      { rental-id: new-rental-id }
      {
        equipment-id: equipment-id,
        renter: tx-sender,
        owner: (get owner equipment-data),
        rental-rate: rental-cost,
        duration-hours: duration-hours,
        deposit-amount: deposit-amount,
        start-time: burn-block-height,
        end-time: (+ burn-block-height duration-hours),
        pickup-latitude: pickup-latitude,
        pickup-longitude: pickup-longitude,
        return-latitude: 0,
        return-longitude: 0,
        is-active: true,
        is-completed: false,
        is-overdue: false,
        damage-claimed: false,
        penalty-amount: u0,
        returned-at: u0
      }
    )
    
    ;; Lock deposit
    (map-set deposit-vault
      { rental-id: new-rental-id }
      {
        amount: deposit-amount,
        locked-at: burn-block-height,
        is-locked: true
      }
    )
    
    ;; Log pickup location
    (map-set location-logs
      { rental-id: new-rental-id, checkpoint: u0 }
      {
        latitude: pickup-latitude,
        longitude: pickup-longitude,
        timestamp: burn-block-height,
        log-type: "pickup"
      }
    )
    
    ;; Update mappings
    (map-set equipment-active-rental { equipment-id: equipment-id } { rental-id: new-rental-id })
    (map-set equipment { equipment-id: equipment-id } (merge equipment-data { is-available: false }))
    
    ;; Update counters
    (var-set rental-id-nonce new-rental-id)
    (var-set total-rentals-count (+ (var-get total-rentals-count) u1))
    (var-set total-deposits-locked (+ (var-get total-deposits-locked) deposit-amount))
    
    ;; Update profiles
    (update-owner-profile (get owner equipment-data) rental-cost 0)
    (update-renter-profile tx-sender rental-cost 1 0)
    
    (ok new-rental-id)
  )
)

(define-public (complete-rental (rental-id uint) (return-latitude int) (return-longitude int))
  (let
    (
      (rental-data (unwrap! (map-get? rentals { rental-id: rental-id }) err-not-found))
      (deposit-data (unwrap! (map-get? deposit-vault { rental-id: rental-id }) err-not-found))
      (equipment-data (unwrap! (map-get? equipment { equipment-id: (get equipment-id rental-data) }) err-not-found))
      (is-late (> burn-block-height (get end-time rental-data)))
      (penalty (if is-late (calculate-penalty (get deposit-amount rental-data) late-penalty-rate) u0))
      (refund-amount (- (get deposit-amount rental-data) penalty))
    )
    (asserts! (is-eq tx-sender (get renter rental-data)) err-unauthorized)
    (asserts! (get is-active rental-data) err-rental-not-active)
    (asserts! (not (get is-completed rental-data)) err-already-returned)
    (asserts! (and (>= return-latitude -90000000) (<= return-latitude 90000000)) err-invalid-gps)
    (asserts! (and (>= return-longitude -180000000) (<= return-longitude 180000000)) err-invalid-gps)
    
    ;; Refund deposit minus penalty
    (if (> refund-amount u0)
      (unwrap! (as-contract (stx-transfer? refund-amount tx-sender (get renter rental-data))) err-transfer-failed)
      true
    )
    
    ;; Transfer penalty to owner if applicable
    (if (> penalty u0)
      (unwrap! (as-contract (stx-transfer? penalty tx-sender (get owner rental-data))) err-transfer-failed)
      true
    )
    
    ;; Update rental record
    (map-set rentals
      { rental-id: rental-id }
      (merge rental-data {
        return-latitude: return-latitude,
        return-longitude: return-longitude,
        is-active: false,
        is-completed: true,
        is-overdue: is-late,
        penalty-amount: penalty,
        returned-at: burn-block-height
      })
    )
    
    ;; Unlock deposit
    (map-set deposit-vault
      { rental-id: rental-id }
      (merge deposit-data { is-locked: false })
    )
    
    ;; Log return location
    (map-set location-logs
      { rental-id: rental-id, checkpoint: u1 }
      {
        latitude: return-latitude,
        longitude: return-longitude,
        timestamp: burn-block-height,
        log-type: "return"
      }
    )
    
    ;; Free up equipment
    (map-delete equipment-active-rental { equipment-id: (get equipment-id rental-data) })
    (map-set equipment 
      { equipment-id: (get equipment-id rental-data) }
      (merge equipment-data {
        is-available: true,
        total-rentals: (+ (get total-rentals equipment-data) u1),
        total-revenue: (+ (get total-revenue equipment-data) (get rental-rate rental-data))
      })
    )
    
    ;; Update counters
    (var-set total-deposits-locked (- (var-get total-deposits-locked) (get deposit-amount rental-data)))
    
    ;; Update profiles
    (update-renter-profile tx-sender u0 -1 (if is-late 1 0))
    
    (ok { refunded: refund-amount, penalty: penalty })
  )
)

(define-public (claim-damage (rental-id uint) (damage-description (string-ascii 500)))
  (let
    (
      (rental-data (unwrap! (map-get? rentals { rental-id: rental-id }) err-not-found))
      (deposit-data (unwrap! (map-get? deposit-vault { rental-id: rental-id }) err-not-found))
      (damage-penalty (calculate-penalty (get deposit-amount rental-data) damage-penalty-rate))
    )
    (asserts! (is-eq tx-sender (get owner rental-data)) err-unauthorized)
    (asserts! (get is-completed rental-data) err-rental-active)
    (asserts! (not (get damage-claimed rental-data)) err-already-exists)
    
    ;; Transfer damage penalty to owner
    (unwrap! (as-contract (stx-transfer? damage-penalty tx-sender (get owner rental-data))) err-transfer-failed)
    
    ;; Update rental with damage claim
    (map-set rentals
      { rental-id: rental-id }
      (merge rental-data {
        damage-claimed: true,
        penalty-amount: (+ (get penalty-amount rental-data) damage-penalty)
      })
    )
    
    ;; Update renter violations
    (update-renter-profile (get renter rental-data) u0 0 1)
    
    (ok damage-penalty)
  )
)

(define-public (log-gps-checkpoint (rental-id uint) (checkpoint uint) (latitude int) (longitude int) (log-type (string-ascii 20)))
  (let
    (
      (rental-data (unwrap! (map-get? rentals { rental-id: rental-id }) err-not-found))
    )
    (asserts! (or (is-eq tx-sender (get renter rental-data)) (is-eq tx-sender (get owner rental-data))) err-unauthorized)
    (asserts! (get is-active rental-data) err-rental-not-active)
    (asserts! (and (>= latitude -90000000) (<= latitude 90000000)) err-invalid-gps)
    (asserts! (and (>= longitude -180000000) (<= longitude 180000000)) err-invalid-gps)
    
    (map-set location-logs
      { rental-id: rental-id, checkpoint: checkpoint }
      {
        latitude: latitude,
        longitude: longitude,
        timestamp: burn-block-height,
        log-type: log-type
      }
    )
    
    (ok true)
  )
)

(define-public (deactivate-equipment (equipment-id uint))
  (let
    (
      (equipment-data (unwrap! (map-get? equipment { equipment-id: equipment-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get owner equipment-data)) err-unauthorized)
    (asserts! (is-none (map-get? equipment-active-rental { equipment-id: equipment-id })) err-rental-active)
    
    (map-set equipment
      { equipment-id: equipment-id }
      (merge equipment-data { is-active: false, is-available: false })
    )
    
    (ok true)
  )
)

(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-amount)
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; title: equipment-vault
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

