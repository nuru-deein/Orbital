# Orbital

Orbital is a Stacks blockchain smart contract for managing intellectual property rights over satellite imagery and geospatial data. It provides an on-chain registry for Earth observation assets, capturing cryptographically verifiable provenance — including capture timestamps, sensor metadata, resolution data, and geographic bounding boxes — alongside a full usage licensing system that supports paid and complimentary licenses, royalty configuration, usage auditing, and dispute resolution.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Contract Architecture](#contract-architecture)
  - [Constants](#constants)
  - [Data Storage](#data-storage)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
  - [Admin Functions](#admin-functions)
- [Error Reference](#error-reference)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [License Cost Model](#license-cost-model)

---

## Overview

Satellite and aerial imagery carries significant commercial, scientific, and governmental value. Orbital solves the provenance and licensing problem for Earth observation data by anchoring asset registration and license issuance on the Stacks blockchain, secured by Bitcoin finality.

Asset owners register imagery with full technical metadata (sensor type, ground resolution, cloud cover, capture timestamp, geospatial bounding box) and an immutable content-addressed URI pointing to the raw data file. Licensees can then purchase or receive licenses with fine-grained terms: license type, duration, usage limits, commercial rights, sublicensing rights, modification rights, territory restrictions, and stated purpose. Every usage event can be recorded on-chain for auditable compliance.

---

## Features

- On-chain registration of satellite imagery assets with full technical and geospatial metadata
- Content-addressed data URI and SHA-256 checksum anchoring for tamper-evident provenance
- Four license types: single-use, subscription, perpetual, and research
- Four sensor categories: optical, radar, infrared, and multispectral
- Paid license purchases with automatic platform fee and owner revenue split
- Complimentary license grants by asset owners
- Per-asset royalty configuration with configurable basis points and recipient
- Block-height-based license expiry with optional perpetual (no-expiry) mode
- Per-license usage counters and on-chain usage event logging
- Asset dispute mechanism that pauses license sales pending resolution
- Owner-to-owner asset transfer
- Comprehensive read-only query surface for frontends and indexers
- Platform fee configurable by contract owner, capped at 10%

---

## Contract Architecture

### Constants

**License Types**

| Constant | Value | Description |
|---|---|---|
| `LICENSE-TYPE-SINGLE-USE` | `u1` | One-time use license |
| `LICENSE-TYPE-SUBSCRIPTION` | `u2` | Time-bounded recurring license |
| `LICENSE-TYPE-PERPETUAL` | `u3` | No expiry, no duration required |
| `LICENSE-TYPE-RESEARCH` | `u4` | Academic or scientific research use |

**Sensor Types**

| Constant | Value | Description |
|---|---|---|
| `SENSOR-OPTICAL` | `u1` | Standard visible-spectrum camera |
| `SENSOR-RADAR` | `u2` | Synthetic aperture radar (SAR) |
| `SENSOR-INFRARED` | `u3` | Thermal or near-infrared sensor |
| `SENSOR-MULTSPEC` | `u4` | Multispectral imager |

**Asset Status**

| Constant | Value | Description |
|---|---|---|
| `STATUS-ACTIVE` | `u1` | Asset is available for licensing |
| `STATUS-INACTIVE` | `u2` | Asset has been deactivated by owner |
| `STATUS-DISPUTED` | `u3` | Asset is under dispute; licensing paused |

---

### Data Storage

**`assets` map** — Core asset record keyed by `asset-id`. Stores owner principal, satellite identifier, capture timestamp (Unix), Stacks block at registration, ground resolution in centimeters, sensor type, geographic bounding box as micro-degree integers (latitude and longitude min/max), cloud cover percentage, data URI, SHA-256 checksum, description, status, base price in micro-STX, and total licenses sold.

**`owner-assets` map** — Index from owner principal to a list of their asset IDs (up to 500).

**`licenses` map** — License record keyed by `license-id`. Stores the linked asset ID, licensee and licensor principals, license type, issuance and expiry blocks, price paid, usage limit, usage count, commercial use flag, sublicense permission, modification permission, territory string, and stated purpose.

**`licensee-licenses` map** — Index from licensee principal to their license IDs (up to 1000).

**`asset-licenses` map** — Index from asset ID to all issued license IDs for that asset (up to 1000).

**`asset-royalties` map** — Optional per-asset royalty configuration storing basis points and recipient principal.

**`usage-logs` map** — Keyed by `(license-id, usage-index)`. Stores the Stacks block, purpose note, and requester principal for each recorded usage event.

**`disputes` map** — Keyed by `asset-id`. Stores the disputing principal, block raised, reason text, and resolved flag.

---

### Public Functions

#### `register-asset`

Registers a new Earth observation asset on-chain and assigns it an auto-incremented asset ID.

| Parameter | Type | Description |
|---|---|---|
| `satellite-id` | `string-ascii 64` | Identifier of the originating satellite or platform |
| `capture-timestamp` | `uint` | Unix timestamp of the image capture |
| `resolution-cm` | `uint` | Ground sample distance in centimeters; must be greater than zero |
| `sensor-type` | `uint` | One of the four `SENSOR-*` constants (1-4) |
| `lat-min` | `int` | Southern boundary in micro-degrees (-90000000 to 90000000) |
| `lat-max` | `int` | Northern boundary in micro-degrees; must be greater than `lat-min` |
| `lon-min` | `int` | Western boundary in micro-degrees (-180000000 to 180000000) |
| `lon-max` | `int` | Eastern boundary in micro-degrees; must be greater than `lon-min` |
| `cloud-cover-pct` | `uint` | Cloud cover percentage (0-100) |
| `data-uri` | `string-ascii 256` | IPFS or Arweave URI pointing to the raw asset file |
| `checksum` | `string-ascii 64` | SHA-256 hex digest of the raw asset for integrity verification |
| `description` | `string-ascii 512` | Human-readable asset description |
| `base-price` | `uint` | Price in micro-STX for a single-use license; must be greater than zero |

Returns `(ok uint)` with the new asset ID on success.

---

#### `update-asset-metadata`

Updates the mutable fields of an existing owned asset. Only the current asset owner may call this function.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the asset to update |
| `data-uri` | `string-ascii 256` | New data URI |
| `description` | `string-ascii 512` | Updated description |
| `base-price` | `uint` | New base price in micro-STX; must be greater than zero |
| `status` | `uint` | New status code (1 = active, 2 = inactive, 3 = disputed) |

Returns `(ok true)` on success.

---

#### `transfer-asset`

Transfers ownership of an asset to a new principal. Only the current owner may call this. The new owner is appended to the `owner-assets` index; the original owner's index entry is not pruned.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the asset to transfer |
| `new-owner` | `principal` | Recipient principal |

Returns `(ok true)` on success.

---

#### `set-asset-royalty`

Configures a royalty rate (in basis points) and recipient address for secondary transactions on a specific asset. Only the asset owner may call this. The royalty rate is capped at 5000 (50%).

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the asset |
| `royalty-bps` | `uint` | Royalty in basis points (e.g., 500 = 5%); maximum 5000 |
| `royalty-recipient` | `principal` | Address to receive royalty payments |

Returns `(ok true)` on success.

---

#### `purchase-license`

Purchases a license for an active asset. The caller pays the full base price: the owner receives the base price minus the platform fee, and the platform fee is transferred to the contract owner. The asset must have `STATUS-ACTIVE`. Perpetual licenses must pass `duration-blocks = 0`; all other license types must pass a positive duration.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the asset to license |
| `license-type` | `uint` | One of the four `LICENSE-TYPE-*` constants (1-4) |
| `duration-blocks` | `uint` | License validity in Stacks blocks; use `0` only for perpetual licenses |
| `usage-limit` | `uint` | Maximum usage events; use `0` for unlimited |
| `commercial-use` | `bool` | Whether commercial use is permitted |
| `sublicense-ok` | `bool` | Whether the licensee may sublicense |
| `modification-ok` | `bool` | Whether the licensee may modify the asset |
| `territory` | `string-ascii 64` | ISO country codes or `"WORLDWIDE"` |
| `purpose` | `string-ascii 256` | Stated intended use |

Returns `(ok uint)` with the new license ID on success.

---

#### `grant-license`

Allows the asset owner to issue a complimentary (zero-cost) license to any principal. No STX transfer occurs.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the asset |
| `licensee` | `principal` | Recipient of the license |
| `license-type` | `uint` | One of the four `LICENSE-TYPE-*` constants (1-4) |
| `duration-blocks` | `uint` | License validity in Stacks blocks; `0` for no expiry |
| `usage-limit` | `uint` | Maximum usage events; `0` for unlimited |
| `commercial-use` | `bool` | Whether commercial use is permitted |
| `sublicense-ok` | `bool` | Whether the licensee may sublicense |
| `modification-ok` | `bool` | Whether the licensee may modify the asset |
| `territory` | `string-ascii 64` | ISO country codes or `"WORLDWIDE"` |
| `purpose` | `string-ascii 256` | Stated intended use |

Returns `(ok uint)` with the new license ID on success.

---

#### `record-usage`

Records a usage event against a valid license held by the caller. Increments the license's internal usage counter and writes a timestamped log entry. Fails if the license has expired or the usage limit has been reached.

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | ID of the license to record usage against |
| `purpose-note` | `string-ascii 128` | Short description of the specific use |

Returns `(ok uint)` with the updated usage count on success.

---

#### `raise-dispute`

Raises a dispute against an asset, immediately setting its status to `STATUS-DISPUTED` and pausing any new license sales. Any principal may raise a dispute against any registered asset.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the asset under dispute |
| `reason` | `string-ascii 512` | Description of the dispute |

Returns `(ok true)` on success.

---

#### `resolve-dispute`

Resolves an open dispute. Only the contract owner may call this function. The asset status is set to either active or inactive based on the resolution outcome.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | ID of the disputed asset |
| `restore-active` | `bool` | `true` sets the asset back to `STATUS-ACTIVE`; `false` sets it to `STATUS-INACTIVE` |

Returns `(ok true)` on success.

---

### Read-Only Functions

#### `get-asset`

Returns the full asset record for the given ID, or `none` if it does not exist.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-license`

Returns the full license record for the given ID, or `none` if it does not exist.

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | License identifier |

---

#### `get-owner-assets`

Returns the list of asset IDs registered by a given principal.

| Parameter | Type | Description |
|---|---|---|
| `owner` | `principal` | Owner address to query |

---

#### `get-licensee-licenses`

Returns the list of license IDs held by a given principal.

| Parameter | Type | Description |
|---|---|---|
| `licensee` | `principal` | Licensee address to query |

---

#### `get-asset-licenses`

Returns all license IDs ever issued for a given asset.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-asset-royalty`

Returns the royalty configuration for a given asset, or `none` if none has been set.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-dispute`

Returns the dispute record for a given asset, or `none` if no dispute exists.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-usage-log`

Returns a single usage log entry for a license, identified by sequential usage index.

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | License identifier |
| `usage-index` | `uint` | Zero-based index of the usage event |

---

#### `check-license-valid`

Returns `true` if the license has not expired by block height and has not exceeded its usage limit.

| Parameter | Type | Description |
|---|---|---|
| `license-id` | `uint` | License identifier |

---

#### `estimate-license-cost`

Returns a cost breakdown for purchasing a license on the given asset at the current platform fee rate. Returns `(ok { total, platform-fee, owner-receives })` or `ERR-ASSET-NOT-FOUND`.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `has-valid-license`

Returns `true` if the specified principal holds at least one currently valid license for the given asset.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |
| `licensee` | `principal` | Address to check |

---

#### `get-asset-bounds`

Returns the geospatial bounding box (`lat-min`, `lat-max`, `lon-min`, `lon-max` in micro-degrees) for an asset.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-asset-timestamps`

Returns `capture-timestamp` (Unix), `registered-block` (Stacks block), and `current-block` for an asset.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-asset-resolution-info`

Returns `resolution-cm`, `sensor-type`, and `cloud-cover-pct` for an asset.

| Parameter | Type | Description |
|---|---|---|
| `asset-id` | `uint` | Asset identifier |

---

#### `get-platform-fee`

Returns the current platform fee in basis points.

---

#### `get-totals`

Returns a summary record with `total-assets`, `total-licenses`, `next-asset-id`, and `next-license-id`.

---

### Admin Functions

#### `set-platform-fee`

Updates the platform fee rate. Only callable by the contract owner. Capped at 1000 basis points (10%).

| Parameter | Type | Description |
|---|---|---|
| `new-fee-bps` | `uint` | New fee in basis points; maximum 1000 |

Returns `(ok true)` on success.

---

## Error Reference

| Error Constant | Code | Description |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller does not have permission |
| `ERR-ASSET-NOT-FOUND` | `u101` | No asset exists with the given ID |
| `ERR-ASSET-ALREADY-EXISTS` | `u102` | Asset ID collision (internal) |
| `ERR-LICENSE-NOT-FOUND` | `u103` | No license exists with the given ID |
| `ERR-LICENSE-EXPIRED` | `u104` | License has expired or usage limit reached |
| `ERR-LICENSE-ALREADY-EXISTS` | `u105` | License already exists (internal) |
| `ERR-INVALID-RESOLUTION` | `u106` | Resolution must be greater than zero |
| `ERR-INVALID-DURATION` | `u107` | Duration incompatible with the chosen license type |
| `ERR-INVALID-PRICE` | `u108` | Price must be greater than zero |
| `ERR-INSUFFICIENT-PAYMENT` | `u109` | STX transfer failed (insufficient balance or allowance) |
| `ERR-ASSET-NOT-ACTIVE` | `u110` | Asset is not in active status |
| `ERR-INVALID-COORDINATES` | `u111` | Bounding box coordinates are out of range or inverted |
| `ERR-TRANSFER-FAILED` | `u112` | Generic transfer failure |
| `ERR-INVALID-PARAMS` | `u113` | One or more parameters failed validation |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2 or later
- Node.js 18 or later (for test tooling)
- A Stacks wallet with STX for testnet or mainnet deployment

### Install Clarinet

```bash
# macOS via Homebrew
brew install clarinet

# Or via the installer script
curl -L https://github.com/hirosystems/clarinet/releases/latest/download/clarinet-linux-x64.tar.gz | tar xz
sudo mv clarinet /usr/local/bin
```

Verify the installation:

```bash
clarinet --version
```

### Set Up the Project

```bash
git clone <repository-url>
cd orbital
clarinet check
```

`clarinet check` performs static analysis on the Clarity source and will report any syntax or type errors.

---

## Running Tests

```bash
# Run all tests with the Clarinet test runner
clarinet test

# Run a specific test file
clarinet test tests/orbital_test.ts

# Run with verbose output
clarinet test --reporter verbose
```

To open the interactive REPL for manual exploration:

```bash
clarinet console
```

Example REPL session:

```clarity
;; Register an asset
(contract-call? .orbital register-asset
  "SENTINEL-2A"
  u1700000000
  u1000
  u1
  -34000000 -33000000
  151000000 152000000
  u5
  "ipfs://bafybeie..."
  "a3f1d2..."
  "Sydney coastline, 2023-11-14"
  u1000000
)

;; Estimate license cost for asset ID 1
(contract-call? .orbital estimate-license-cost u1)

;; Check if a principal has a valid license
(contract-call? .orbital has-valid-license u1 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM)
```

---

## Deployment

### Testnet Deployment

1. Configure your deployer account in `settings/Testnet.toml`:

```toml
[network]
name = "testnet"

[accounts.deployer]
mnemonic = "your twenty four word seed phrase goes here"
```

2. Deploy to Stacks testnet:

```bash
clarinet deployments apply --testnet --manifest deployments/default.devnet-plan.yaml
```

Or using the Stacks CLI directly:

```bash
stx deploy_contract orbital.clar orbital \
  --testnet \
  --privateKey <your-private-key> \
  --fee 2000
```

3. Confirm the deployment by looking up the contract on the [Stacks Explorer (testnet)](https://explorer.hiro.so/?chain=testnet).

### Mainnet Deployment

1. Update `settings/Mainnet.toml` with your deployer credentials.

2. Run a final check and generate the deployment plan:

```bash
clarinet check
clarinet deployments generate --mainnet
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. Verify the deployed contract on the [Stacks Explorer (mainnet)](https://explorer.hiro.so/).

### Post-Deployment Configuration

After deployment, the contract owner may optionally adjust the platform fee from its default of 250 basis points (2.5%):

```clarity
(contract-call? .orbital set-platform-fee u200)
```

---

## License Cost Model

When a licensee calls `purchase-license`, the base price set by the asset owner is split as follows:

```
Total paid by licensee  = base-price
Platform fee            = base-price * platform-fee-bps / 10000
Owner receives          = base-price - platform-fee
```

The default platform fee is 250 basis points (2.50%). The contract owner may update this value up to a maximum of 1000 basis points (10.00%).

Use `estimate-license-cost` to retrieve the current breakdown for any asset before purchasing.