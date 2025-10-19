;; FarmShare - Agricultural Produce Tokenization Platform

(define-constant farm-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-low-balance (err u101))
(define-constant err-operation-failed (err u102))
(define-constant err-invalid-rate (err u103))
(define-constant err-invalid-volume (err u104))
(define-constant err-invalid-rate-value (err u105))
(define-constant err-redemption-failed (err u106))
(define-constant err-cannot-self-purchase (err u107))
(define-constant err-storage-exceeded (err u108))
(define-constant err-invalid-storage-limit (err u109))
(define-constant err-invalid-transfer (err u110))

(define-data-var produce-rate uint u100)
(define-data-var max-produce-volume uint u10000)
(define-data-var transaction-fee uint u5)
(define-data-var redemption-rate uint u90)
(define-data-var storage-capacity uint u1000000)
(define-data-var current-storage uint u0)

(define-map farmer-inventory principal uint)
(define-map farmer-wallet principal uint)
(define-map marketplace-offers {farmer: principal} {volume: uint, offer-rate: uint})

(define-private (calc-transaction-fee (amount uint))
  (/ (* amount (var-get transaction-fee)) u100))

(define-private (calc-redemption-value (volume uint))
  (/ (* volume (var-get produce-rate) (var-get redemption-rate)) u100))

(define-private (modify-storage (change int))
  (let ((current (var-get current-storage))
        (new-storage (if (< change 0)
                        (if (>= current (to-uint (- 0 change)))
                            (- current (to-uint (- 0 change))) u0)
                        (+ current (to-uint change)))))
    (asserts! (<= new-storage (var-get storage-capacity)) err-storage-exceeded)
    (var-set current-storage new-storage)
    (ok true)))

(define-public (set-produce-rate (rate uint))
  (begin
    (asserts! (is-eq tx-sender farm-owner) err-not-authorized)
    (asserts! (> rate u0) err-invalid-rate)
    (var-set produce-rate rate)
    (ok true)))

(define-public (set-transaction-fee (fee uint))
  (begin
    (asserts! (is-eq tx-sender farm-owner) err-not-authorized)
    (asserts! (<= fee u100) err-invalid-rate-value)
    (var-set transaction-fee fee)
    (ok true)))

(define-public (set-redemption-rate (rate uint))
  (begin
    (asserts! (is-eq tx-sender farm-owner) err-not-authorized)
    (asserts! (<= rate u100) err-invalid-rate-value)
    (var-set redemption-rate rate)
    (ok true)))

(define-public (set-storage-capacity (capacity uint))
  (begin
    (asserts! (is-eq tx-sender farm-owner) err-not-authorized)
    (asserts! (>= capacity (var-get current-storage)) err-invalid-storage-limit)
    (var-set storage-capacity capacity)
    (ok true)))

(define-public (create-offer (volume uint) (offer-rate uint))
  (let ((inventory (default-to u0 (map-get? farmer-inventory tx-sender)))
        (existing-offer (get volume (default-to {volume: u0, offer-rate: u0}
                        (map-get? marketplace-offers {farmer: tx-sender}))))
        (total-offer (+ volume existing-offer)))
    (asserts! (> volume u0) err-invalid-volume)
    (asserts! (> offer-rate u0) err-invalid-rate)
    (asserts! (>= inventory total-offer) err-low-balance)
    (try! (modify-storage (to-int volume)))
    (map-set marketplace-offers {farmer: tx-sender} {volume: total-offer, offer-rate: offer-rate})
    (ok true)))

(define-public (cancel-offer (volume uint))
  (let ((offer (get volume (default-to {volume: u0, offer-rate: u0}
               (map-get? marketplace-offers {farmer: tx-sender})))))
    (asserts! (>= offer volume) err-low-balance)
    (try! (modify-storage (- 0 (to-int volume))))
    (map-set marketplace-offers {farmer: tx-sender}
             {volume: (- offer volume),
              offer-rate: (get offer-rate (default-to {volume: u0, offer-rate: u0}
                          (map-get? marketplace-offers {farmer: tx-sender})))})
    (ok true)))

(define-public (buy-produce (seller principal) (volume uint))
  (let ((offer (default-to {volume: u0, offer-rate: u0}
               (map-get? marketplace-offers {farmer: seller})))
        (base-price (* volume (get offer-rate offer)))
        (fee (calc-transaction-fee base-price))
        (total-price (+ base-price fee))
        (seller-inventory (default-to u0 (map-get? farmer-inventory seller)))
        (buyer-wallet (default-to u0 (map-get? farmer-wallet tx-sender)))
        (seller-wallet (default-to u0 (map-get? farmer-wallet seller)))
        (owner-wallet (default-to u0 (map-get? farmer-wallet farm-owner))))
    (asserts! (not (is-eq tx-sender seller)) err-cannot-self-purchase)
    (asserts! (> volume u0) err-invalid-volume)
    (asserts! (>= (get volume offer) volume) err-low-balance)
    (asserts! (>= seller-inventory volume) err-low-balance)
    (asserts! (>= buyer-wallet total-price) err-low-balance)
    (map-set farmer-inventory seller (- seller-inventory volume))
    (map-set marketplace-offers {farmer: seller}
             {volume: (- (get volume offer) volume), offer-rate: (get offer-rate offer)})
    (map-set farmer-wallet tx-sender (- buyer-wallet total-price))
    (map-set farmer-inventory tx-sender
             (+ (default-to u0 (map-get? farmer-inventory tx-sender)) volume))
    (map-set farmer-wallet seller (+ seller-wallet base-price))
    (map-set farmer-wallet farm-owner (+ owner-wallet fee))
    (ok true)))

(define-public (redeem-produce (volume uint))
  (let ((inventory (default-to u0 (map-get? farmer-inventory tx-sender)))
        (redemption-value (calc-redemption-value volume))
        (owner-wallet (default-to u0 (map-get? farmer-wallet farm-owner))))
    (asserts! (> volume u0) err-invalid-volume)
    (asserts! (>= inventory volume) err-low-balance)
    (asserts! (>= owner-wallet redemption-value) err-redemption-failed)
    (map-set farmer-inventory tx-sender (- inventory volume))
    (map-set farmer-wallet tx-sender
             (+ (default-to u0 (map-get? farmer-wallet tx-sender)) redemption-value))
    (map-set farmer-wallet farm-owner (- owner-wallet redemption-value))
    (map-set farmer-inventory farm-owner
             (+ (default-to u0 (map-get? farmer-inventory farm-owner)) volume))
    (try! (modify-storage (- 0 (to-int volume))))
    (ok true)))

;; NEW FUNCTION 1: Transfer produce between farmers (peer-to-peer)
(define-public (transfer-produce (recipient principal) (volume uint))
  (let ((sender-inventory (default-to u0 (map-get? farmer-inventory tx-sender)))
        (recipient-inventory (default-to u0 (map-get? farmer-inventory recipient))))
    (asserts! (not (is-eq tx-sender recipient)) err-invalid-transfer)
    (asserts! (> volume u0) err-invalid-volume)
    (asserts! (>= sender-inventory volume) err-low-balance)
    (map-set farmer-inventory tx-sender (- sender-inventory volume))
    (map-set farmer-inventory recipient (+ recipient-inventory volume))
    (ok true)))

;; NEW FUNCTION 2: Deposit funds to wallet
(define-public (deposit-funds (amount uint))
  (let ((current-balance (default-to u0 (map-get? farmer-wallet tx-sender))))
    (asserts! (> amount u0) err-invalid-volume)
    (map-set farmer-wallet tx-sender (+ current-balance amount))
    (ok true)))

;; NEW FUNCTION 3: Batch update offer rate without changing volume
(define-public (update-offer-rate (new-rate uint))
  (let ((current-offer (default-to {volume: u0, offer-rate: u0}
                       (map-get? marketplace-offers {farmer: tx-sender}))))
    (asserts! (> (get volume current-offer) u0) err-low-balance)
    (asserts! (> new-rate u0) err-invalid-rate)
    (map-set marketplace-offers {farmer: tx-sender}
             {volume: (get volume current-offer), offer-rate: new-rate})
    (ok true)))

(define-read-only (get-produce-rate)
  (ok (var-get produce-rate)))

(define-read-only (get-transaction-fee)
  (ok (var-get transaction-fee)))

(define-read-only (get-redemption-rate)
  (ok (var-get redemption-rate)))

(define-read-only (get-farmer-inventory (farmer principal))
  (ok (default-to u0 (map-get? farmer-inventory farmer))))

(define-read-only (get-farmer-wallet (farmer principal))
  (ok (default-to u0 (map-get? farmer-wallet farmer))))

(define-read-only (get-marketplace-offer (farmer principal))
  (ok (default-to {volume: u0, offer-rate: u0} (map-get? marketplace-offers {farmer: farmer}))))

(define-read-only (get-max-produce-volume)
  (ok (var-get max-produce-volume)))

(define-read-only (get-current-storage)
  (ok (var-get current-storage)))

(define-read-only (get-storage-capacity)
  (ok (var-get storage-capacity)))

(define-public (set-max-produce-volume (volume uint))
  (begin
    (asserts! (is-eq tx-sender farm-owner) err-not-authorized)
    (asserts! (> volume u0) err-invalid-volume)
    (var-set max-produce-volume volume)
    (ok true)))