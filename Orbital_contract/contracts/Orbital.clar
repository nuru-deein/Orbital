;; Orbital - Satellite Imagery and Geospatial Data IP Management
;; Manages capture timestamps, resolution metadata, and usage licensing
;; for Earth observation assets on the Stacks blockchain.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-ASSET-NOT-FOUND        (err u101))
(define-constant ERR-ASSET-ALREADY-EXISTS   (err u102))
(define-constant ERR-LICENSE-NOT-FOUND      (err u103))
(define-constant ERR-LICENSE-EXPIRED        (err u104))
(define-constant ERR-LICENSE-ALREADY-EXISTS (err u105))
(define-constant ERR-INVALID-RESOLUTION     (err u106))
(define-constant ERR-INVALID-DURATION       (err u107))
(define-constant ERR-INVALID-PRICE          (err u108))
(define-constant ERR-INSUFFICIENT-PAYMENT   (err u109))
(define-constant ERR-ASSET-NOT-ACTIVE       (err u110))
(define-constant ERR-INVALID-COORDINATES    (err u111))
(define-constant ERR-TRANSFER-FAILED        (err u112))
(define-constant ERR-INVALID-PARAMS         (err u113))

;; License types
(define-constant LICENSE-TYPE-SINGLE-USE   u1)
(define-constant LICENSE-TYPE-SUBSCRIPTION u2)
(define-constant LICENSE-TYPE-PERPETUAL    u3)
(define-constant LICENSE-TYPE-RESEARCH     u4)

;; Sensor types
(define-constant SENSOR-OPTICAL   u1)
(define-constant SENSOR-RADAR     u2)
(define-constant SENSOR-INFRARED  u3)
(define-constant SENSOR-MULTSPEC  u4)

;; Asset status
(define-constant STATUS-ACTIVE   u1)
(define-constant STATUS-INACTIVE u2)
(define-constant STATUS-DISPUTED u3)

;; ============================================================
;; DATA VARS
;; ============================================================

(define-data-var next-asset-id   uint u1)
(define-data-var next-license-id uint u1)
(define-data-var platform-fee-bps uint u250) ;; 2.50% in basis points
(define-data-var total-assets    uint u0)
(define-data-var total-licenses  uint u0)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; Core satellite imagery asset record
(define-map assets
  { asset-id: uint }
  {
    owner:               principal,
    satellite-id:        (string-ascii 64),
    capture-timestamp:   uint,        ;; Unix timestamp of image capture
    registered-block:    uint,        ;; Stacks block at registration
    resolution-cm:       uint,        ;; Ground resolution in centimeters
    sensor-type:         uint,        ;; One of SENSOR-* constants
    lat-min:             int,         ;; Bounding box - min latitude  (micro-degrees)
    lat-max:             int,         ;; Bounding box - max latitude  (micro-degrees)
    lon-min:             int,         ;; Bounding box - min longitude (micro-degrees)
    lon-max:             int,         ;; Bounding box - max longitude (micro-degrees)
    cloud-cover-pct:     uint,        ;; 0-100
    data-uri:            (string-ascii 256), ;; IPFS / Arweave URI to asset data
    checksum:            (string-ascii 64),  ;; SHA-256 hex of raw asset
    description:         (string-ascii 512),
    status:              uint,
    base-price:          uint,        ;; Price in micro-STX for single-use license
    total-licenses-sold: uint
  }
)

;; Index: owner -> list of asset IDs (up to 500 assets per owner)
(define-map owner-assets
  { owner: principal }
  { asset-ids: (list 500 uint) }
)

;; License record
(define-map licenses
  { license-id: uint }
  {
    asset-id:        uint,
    licensee:        principal,
    licensor:        principal,
    license-type:    uint,
    issued-block:    uint,
    expires-block:   uint,   ;; 0 = perpetual
    price-paid:      uint,
    usage-limit:     uint,   ;; 0 = unlimited
    usage-count:     uint,
    commercial-use:  bool,
    sublicense-ok:   bool,
    modification-ok: bool,
    territory:       (string-ascii 64),  ;; ISO codes or "WORLDWIDE"
    purpose:         (string-ascii 256)
  }
)

;; Index: licensee -> list of license IDs (up to 1000 licenses per user)
(define-map licensee-licenses
  { licensee: principal }
  { license-ids: (list 1000 uint) }
)

;; Index: asset-id -> list of license IDs
(define-map asset-licenses
  { asset-id: uint }
  { license-ids: (list 1000 uint) }
)

;; Royalty overrides per asset (optional, falls back to platform default)
(define-map asset-royalties
  { asset-id: uint }
  {
    royalty-bps:       uint,   ;; basis points for secondary transactions
    royalty-recipient: principal
  }
)

;; Usage log for auditing
(define-map usage-logs
  { license-id: uint, usage-index: uint }
  {
    logged-block: uint,
    purpose-note: (string-ascii 128),
    requester:    principal
  }
)

;; Dispute records
(define-map disputes
  { asset-id: uint }
  {
    raised-by:    principal,
    raised-block: uint,
    reason:       (string-ascii 512),
    resolved:     bool
  }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-owner (asset-id uint) (caller principal))
  (match (map-get? assets { asset-id: asset-id })
    asset (is-eq (get owner asset) caller)
    false
  )
)

(define-private (is-license-valid (license-id uint))
  (match (map-get? licenses { license-id: license-id })
    lic (and
          (or
            (is-eq (get expires-block lic) u0)
            (>= (get expires-block lic) stacks-block-height)
          )
          (or
            (is-eq (get usage-limit lic) u0)
            (< (get usage-count lic) (get usage-limit lic))
          )
        )
    false
  )
)

(define-private (append-to-owner-assets (owner principal) (asset-id uint))
  (let ((current (default-to { asset-ids: (list) }
                   (map-get? owner-assets { owner: owner }))))
    (map-set owner-assets
      { owner: owner }
      { asset-ids: (unwrap-panic
                     (as-max-len? (append (get asset-ids current) asset-id) u500)) }
    )
  )
)

(define-private (append-to-licensee-licenses (licensee principal) (license-id uint))
  (let ((current (default-to { license-ids: (list) }
                   (map-get? licensee-licenses { licensee: licensee }))))
    (map-set licensee-licenses
      { licensee: licensee }
      { license-ids: (unwrap-panic
                       (as-max-len? (append (get license-ids current) license-id) u1000)) }
    )
  )
)

(define-private (append-to-asset-licenses (asset-id uint) (license-id uint))
  (let ((current (default-to { license-ids: (list) }
                   (map-get? asset-licenses { asset-id: asset-id }))))
    (map-set asset-licenses
      { asset-id: asset-id }
      { license-ids: (unwrap-panic
                       (as-max-len? (append (get license-ids current) license-id) u1000)) }
    )
  )
)

(define-private (calc-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-bps)) u10000)
)

;; ============================================================
;; PUBLIC FUNCTIONS - ASSET MANAGEMENT
;; ============================================================

;; Register a new Earth observation asset
(define-public (register-asset
    (satellite-id      (string-ascii 64))
    (capture-timestamp uint)
    (resolution-cm     uint)
    (sensor-type       uint)
    (lat-min           int)
    (lat-max           int)
    (lon-min           int)
    (lon-max           int)
    (cloud-cover-pct   uint)
    (data-uri          (string-ascii 256))
    (checksum          (string-ascii 64))
    (description       (string-ascii 512))
    (base-price        uint)
  )
  (let
    (
      (asset-id (var-get next-asset-id))
    )
    ;; Validate inputs
    (asserts! (> resolution-cm u0)           ERR-INVALID-RESOLUTION)
    (asserts! (<= cloud-cover-pct u100)      ERR-INVALID-PARAMS)
    (asserts! (> base-price u0)              ERR-INVALID-PRICE)
    (asserts! (and (>= sensor-type u1)
                   (<= sensor-type u4))      ERR-INVALID-PARAMS)
    ;; lat range: -90_000000 to 90_000000 micro-degrees
    (asserts! (and (>= lat-min -90000000)
                   (<= lat-max  90000000)
                   (< lat-min lat-max))      ERR-INVALID-COORDINATES)
    ;; lon range: -180_000000 to 180_000000 micro-degrees
    (asserts! (and (>= lon-min -180000000)
                   (<= lon-max  180000000)
                   (< lon-min lon-max))      ERR-INVALID-COORDINATES)

    (map-set assets { asset-id: asset-id }
      {
        owner:               tx-sender,
        satellite-id:        satellite-id,
        capture-timestamp:   capture-timestamp,
        registered-block:    stacks-block-height,
        resolution-cm:       resolution-cm,
        sensor-type:         sensor-type,
        lat-min:             lat-min,
        lat-max:             lat-max,
        lon-min:             lon-min,
        lon-max:             lon-max,
        cloud-cover-pct:     cloud-cover-pct,
        data-uri:            data-uri,
        checksum:            checksum,
        description:         description,
        status:              STATUS-ACTIVE,
        base-price:          base-price,
        total-licenses-sold: u0
      }
    )
    (append-to-owner-assets tx-sender asset-id)
    (var-set next-asset-id  (+ asset-id u1))
    (var-set total-assets   (+ (var-get total-assets) u1))
    (ok asset-id)
  )
)

;; Update mutable metadata on an owned asset
(define-public (update-asset-metadata
    (asset-id    uint)
    (data-uri    (string-ascii 256))
    (description (string-ascii 512))
    (base-price  uint)
    (status      uint)
  )
  (let ((asset (unwrap! (map-get? assets { asset-id: asset-id }) ERR-ASSET-NOT-FOUND)))
    (asserts! (is-eq (get owner asset) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> base-price u0)               ERR-INVALID-PRICE)
    (asserts! (and (>= status u1) (<= status u3)) ERR-INVALID-PARAMS)
    (map-set assets { asset-id: asset-id }
      (merge asset { data-uri: data-uri, description: description,
                     base-price: base-price, status: status })
    )
    (ok true)
  )
)

;; Transfer ownership of an asset to a new principal
(define-public (transfer-asset (asset-id uint) (new-owner principal))
  (let ((asset (unwrap! (map-get? assets { asset-id: asset-id }) ERR-ASSET-NOT-FOUND)))
    (asserts! (is-eq (get owner asset) tx-sender) ERR-NOT-AUTHORIZED)
    (map-set assets { asset-id: asset-id } (merge asset { owner: new-owner }))
    (append-to-owner-assets new-owner asset-id)
    (ok true)
  )
)

;; Set royalty configuration for an asset
(define-public (set-asset-royalty
    (asset-id          uint)
    (royalty-bps       uint)
    (royalty-recipient principal)
  )
  (let ((asset (unwrap! (map-get? assets { asset-id: asset-id }) ERR-ASSET-NOT-FOUND)))
    (asserts! (is-eq (get owner asset) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (<= royalty-bps u5000) ERR-INVALID-PARAMS) ;; max 50%
    (map-set asset-royalties { asset-id: asset-id }
      { royalty-bps: royalty-bps, royalty-recipient: royalty-recipient }
    )
    (ok true)
  )
)

;; ============================================================
;; PUBLIC FUNCTIONS - LICENSING
;; ============================================================

;; Purchase a license for an asset
(define-public (purchase-license
    (asset-id        uint)
    (license-type    uint)
    (duration-blocks uint)   ;; 0 = perpetual (only valid with LICENSE-TYPE-PERPETUAL)
    (usage-limit     uint)   ;; 0 = unlimited
    (commercial-use  bool)
    (sublicense-ok   bool)
    (modification-ok bool)
    (territory       (string-ascii 64))
    (purpose         (string-ascii 256))
  )
  (let
    (
      (asset      (unwrap! (map-get? assets { asset-id: asset-id }) ERR-ASSET-NOT-FOUND))
      (license-id (var-get next-license-id))
      (price      (get base-price asset))
      (owner      (get owner asset))
      (fee        (calc-platform-fee price))
      (owner-cut  (- price fee))
      (expires    (if (is-eq duration-blocks u0)
                    u0
                    (+ stacks-block-height duration-blocks)))
    )
    ;; Checks
    (asserts! (is-eq (get status asset) STATUS-ACTIVE) ERR-ASSET-NOT-ACTIVE)
    (asserts! (and (>= license-type u1) (<= license-type u4)) ERR-INVALID-PARAMS)
    ;; Perpetual license must have duration 0
    (asserts!
      (or (not (is-eq license-type LICENSE-TYPE-PERPETUAL))
          (is-eq duration-blocks u0))
      ERR-INVALID-DURATION
    )
    ;; Non-perpetual licenses must have a positive duration
    (asserts!
      (or (is-eq license-type LICENSE-TYPE-PERPETUAL)
          (> duration-blocks u0))
      ERR-INVALID-DURATION
    )

    ;; Collect payment: owner cut
    (unwrap! (stx-transfer? owner-cut tx-sender owner)          ERR-INSUFFICIENT-PAYMENT)
    ;; Collect platform fee to contract owner
    (unwrap! (stx-transfer? fee        tx-sender CONTRACT-OWNER) ERR-INSUFFICIENT-PAYMENT)

    ;; Record license
    (map-set licenses { license-id: license-id }
      {
        asset-id:        asset-id,
        licensee:        tx-sender,
        licensor:        owner,
        license-type:    license-type,
        issued-block:    stacks-block-height,
        expires-block:   expires,
        price-paid:      price,
        usage-limit:     usage-limit,
        usage-count:     u0,
        commercial-use:  commercial-use,
        sublicense-ok:   sublicense-ok,
        modification-ok: modification-ok,
        territory:       territory,
        purpose:         purpose
      }
    )

    ;; Update indexes
    (append-to-licensee-licenses tx-sender license-id)
    (append-to-asset-licenses asset-id license-id)

    ;; Update asset license counter
    (map-set assets { asset-id: asset-id }
      (merge asset { total-licenses-sold: (+ (get total-licenses-sold asset) u1) })
    )

    (var-set next-license-id (+ license-id u1))
    (var-set total-licenses  (+ (var-get total-licenses) u1))
    (ok license-id)
  )
)

;; Asset owner grants a complimentary (zero-cost) license
(define-public (grant-license
    (asset-id        uint)
    (licensee        principal)
    (license-type    uint)
    (duration-blocks uint)
    (usage-limit     uint)
    (commercial-use  bool)
    (sublicense-ok   bool)
    (modification-ok bool)
    (territory       (string-ascii 64))
    (purpose         (string-ascii 256))
  )
  (let
    (
      (asset      (unwrap! (map-get? assets { asset-id: asset-id }) ERR-ASSET-NOT-FOUND))
      (license-id (var-get next-license-id))
      (expires    (if (is-eq duration-blocks u0)
                    u0
                    (+ stacks-block-height duration-blocks)))
    )
    (asserts! (is-eq (get owner asset) tx-sender)       ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status asset) STATUS-ACTIVE)  ERR-ASSET-NOT-ACTIVE)
    (asserts! (and (>= license-type u1) (<= license-type u4)) ERR-INVALID-PARAMS)

    (map-set licenses { license-id: license-id }
      {
        asset-id:        asset-id,
        licensee:        licensee,
        licensor:        tx-sender,
        license-type:    license-type,
        issued-block:    stacks-block-height,
        expires-block:   expires,
        price-paid:      u0,
        usage-limit:     usage-limit,
        usage-count:     u0,
        commercial-use:  commercial-use,
        sublicense-ok:   sublicense-ok,
        modification-ok: modification-ok,
        territory:       territory,
        purpose:         purpose
      }
    )

    (append-to-licensee-licenses licensee license-id)
    (append-to-asset-licenses asset-id license-id)
    (map-set assets { asset-id: asset-id }
      (merge asset { total-licenses-sold: (+ (get total-licenses-sold asset) u1) })
    )

    (var-set next-license-id (+ license-id u1))
    (var-set total-licenses  (+ (var-get total-licenses) u1))
    (ok license-id)
  )
)

;; Record a usage event against a valid license
(define-public (record-usage
    (license-id   uint)
    (purpose-note (string-ascii 128))
  )
  (let ((lic (unwrap! (map-get? licenses { license-id: license-id }) ERR-LICENSE-NOT-FOUND)))
    (asserts! (is-eq (get licensee lic) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-license-valid license-id)        ERR-LICENSE-EXPIRED)

    (let ((new-count (+ (get usage-count lic) u1)))
      (map-set licenses { license-id: license-id }
        (merge lic { usage-count: new-count })
      )
      (map-set usage-logs
        { license-id: license-id, usage-index: (- new-count u1) }
        {
          logged-block: stacks-block-height,
          purpose-note: purpose-note,
          requester:    tx-sender
        }
      )
      (ok new-count)
    )
  )
)

;; ============================================================
;; PUBLIC FUNCTIONS - DISPUTES
;; ============================================================

;; Raise a dispute against an asset (e.g., ownership conflict, false metadata)
(define-public (raise-dispute (asset-id uint) (reason (string-ascii 512)))
  (let ((asset (unwrap! (map-get? assets { asset-id: asset-id }) ERR-ASSET-NOT-FOUND)))
    (map-set disputes { asset-id: asset-id }
      {
        raised-by:    tx-sender,
        raised-block: stacks-block-height,
        reason:       reason,
        resolved:     false
      }
    )
    ;; Flag the asset as disputed, pausing new license sales
    (map-set assets { asset-id: asset-id }
      (merge asset { status: STATUS-DISPUTED })
    )
    (ok true)
  )
)

;; Contract owner resolves a dispute and sets the asset's final status
(define-public (resolve-dispute (asset-id uint) (restore-active bool))
  (let
    (
      (asset   (unwrap! (map-get? assets   { asset-id: asset-id }) ERR-ASSET-NOT-FOUND))
      (dispute (unwrap! (map-get? disputes { asset-id: asset-id }) ERR-ASSET-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set disputes { asset-id: asset-id } (merge dispute { resolved: true }))
    (map-set assets   { asset-id: asset-id }
      (merge asset { status: (if restore-active STATUS-ACTIVE STATUS-INACTIVE) })
    )
    (ok true)
  )
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

;; Update the platform fee rate (contract owner only, capped at 10%)
(define-public (set-platform-fee (new-fee-bps uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee-bps u1000)           ERR-INVALID-PARAMS)
    (var-set platform-fee-bps new-fee-bps)
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-asset (asset-id uint))
  (map-get? assets { asset-id: asset-id })
)

(define-read-only (get-license (license-id uint))
  (map-get? licenses { license-id: license-id })
)

(define-read-only (get-owner-assets (owner principal))
  (default-to { asset-ids: (list) }
    (map-get? owner-assets { owner: owner }))
)

(define-read-only (get-licensee-licenses (licensee principal))
  (default-to { license-ids: (list) }
    (map-get? licensee-licenses { licensee: licensee }))
)

(define-read-only (get-asset-licenses (asset-id uint))
  (default-to { license-ids: (list) }
    (map-get? asset-licenses { asset-id: asset-id }))
)

(define-read-only (get-asset-royalty (asset-id uint))
  (map-get? asset-royalties { asset-id: asset-id })
)

(define-read-only (get-dispute (asset-id uint))
  (map-get? disputes { asset-id: asset-id })
)

(define-read-only (get-usage-log (license-id uint) (usage-index uint))
  (map-get? usage-logs { license-id: license-id, usage-index: usage-index })
)

(define-read-only (check-license-valid (license-id uint))
  (is-license-valid license-id)
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-bps)
)

(define-read-only (get-totals)
  {
    total-assets:    (var-get total-assets),
    total-licenses:  (var-get total-licenses),
    next-asset-id:   (var-get next-asset-id),
    next-license-id: (var-get next-license-id)
  }
)

;; Estimate the STX cost breakdown for purchasing a license on a given asset
(define-read-only (estimate-license-cost (asset-id uint))
  (match (map-get? assets { asset-id: asset-id })
    asset
      (let
        (
          (price     (get base-price asset))
          (fee       (calc-platform-fee price))
          (owner-cut (- price fee))
        )
        (ok { total: price, platform-fee: fee, owner-receives: owner-cut })
      )
    ERR-ASSET-NOT-FOUND
  )
)

;; Check whether a principal holds at least one valid license for an asset
(define-read-only (has-valid-license (asset-id uint) (licensee principal))
  (let
    (
      (lic-data (default-to { license-ids: (list) }
                  (map-get? asset-licenses { asset-id: asset-id })))
    )
    (get found
      (fold check-one-license
        (get license-ids lic-data)
        { found: false, licensee: licensee }
      )
    )
  )
)

(define-private (check-one-license
    (license-id uint)
    (acc { found: bool, licensee: principal })
  )
  (if (get found acc)
    acc
    (match (map-get? licenses { license-id: license-id })
      lic (if (and (is-eq (get licensee lic) (get licensee acc))
                   (is-license-valid license-id))
              (merge acc { found: true })
              acc)
      acc
    )
  )
)

;; Get the geospatial bounding box for an asset
(define-read-only (get-asset-bounds (asset-id uint))
  (match (map-get? assets { asset-id: asset-id })
    asset (ok {
               lat-min: (get lat-min asset),
               lat-max: (get lat-max asset),
               lon-min: (get lon-min asset),
               lon-max: (get lon-max asset)
             })
    ERR-ASSET-NOT-FOUND
  )
)

;; Get timing metadata for an asset (capture time, registration block)
(define-read-only (get-asset-timestamps (asset-id uint))
  (match (map-get? assets { asset-id: asset-id })
    asset (ok {
               capture-timestamp: (get capture-timestamp asset),
               registered-block:  (get registered-block asset),
               current-block:     stacks-block-height
             })
    ERR-ASSET-NOT-FOUND
  )
)

;; Get resolution and sensor metadata for an asset
(define-read-only (get-asset-resolution-info (asset-id uint))
  (match (map-get? assets { asset-id: asset-id })
    asset (ok {
               resolution-cm:   (get resolution-cm asset),
               sensor-type:     (get sensor-type asset),
               cloud-cover-pct: (get cloud-cover-pct asset)
             })
    ERR-ASSET-NOT-FOUND
  )
)
