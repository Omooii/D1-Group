// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title D-mart Pay Guard (local/testnet prototype)
/// @notice Merchant-signed stablecoin invoice payments with payer spending caps,
///         replay protection, optional relayer fee deduction in the same
///         stablecoin, and on-chain receipt hashes.
/// @dev Prototype for Arbitrum Open House São Paulo. Not audited, not live.
///      The contract never custodies funds: it pulls from the payer via
///      allowance and forwards to the merchant (and optional fee recipient)
///      in the same transaction. There is no admin withdrawal path.
contract DMartPayGuard {
    // ------------------------------------------------------------------ types
    struct Invoice {
        address merchant; // recipient of `amount`; also the invoice signer
        address payer; // address(0) = any payer may pay
        address token; // must be allowlisted
        uint256 amount; // raw token units paid to merchant
        uint256 feeAmount; // raw units of same token to feeRecipient (0 = sponsored)
        address feeRecipient; // relayer/sponsor reimbursement target
        uint256 expiry; // unix seconds; payment must be <= expiry
        uint256 nonce; // merchant-chosen uniqueness
        bytes32 memoHash; // hash of off-chain order details (QR payload)
    }

    struct SpendingCap {
        uint256 cap; // max raw units per window; 0 = payments blocked (fail closed)
        uint256 windowSeconds;
        uint256 windowStart;
        uint256 spentInWindow;
    }

    // ------------------------------------------------------------------ state
    address public owner;
    address public pendingOwner;
    address public guardian; // may pause, may not unpause or move funds
    bool public paused;

    mapping(address => bool) public tokenAllowlisted;
    mapping(bytes32 => bool) public invoiceUsed;
    mapping(bytes32 => bool) public invoiceCancelled;
    mapping(bytes32 => bytes32) public receiptOf; // invoiceId => receiptHash
    mapping(address => mapping(address => SpendingCap)) public spendingCaps;

    uint256 private _reentrancyLock = 1;

    /// @notice A signed invoice may not stay payable forever: a leaked or
    ///         photographed QR must die on its own. 30 days is generous for
    ///         a merchant invoice; daily-needs QRs should use minutes/hours.
    uint256 public constant MAX_INVOICE_VALIDITY = 30 days;
    /// @notice Cap windows are bounded so windowStart + windowSeconds can
    ///         never overflow and brick remainingCap()/payments.
    uint256 public constant MAX_CAP_WINDOW = 365 days;

    // ----------------------------------------------------------------- events
    event OwnershipTransferStarted(address indexed current, address indexed pending);
    event OwnershipTransferred(address indexed previous, address indexed current);
    event GuardianSet(address indexed guardian);
    event Paused(address indexed by);
    event Unpaused(address indexed by);
    event TokenAllowlistSet(address indexed token, bool allowed);
    event SpendingCapSet(address indexed payer, address indexed token, uint256 cap, uint256 windowSeconds);
    event InvoiceCancelled(bytes32 indexed invoiceId, address indexed merchant);
    event PaymentReceipt(
        bytes32 indexed invoiceId,
        bytes32 indexed receiptHash,
        address indexed payer,
        address merchant,
        address token,
        uint256 amount,
        uint256 feeAmount
    );

    // ----------------------------------------------------------------- errors
    error NotOwner();
    error NotPendingOwner();
    error NotGuardianOrOwner();
    error PausedError();
    error ZeroAddress();
    error TokenNotAllowlisted();
    error AmountZero();
    error InvoiceExpired();
    error InvoiceAlreadyUsed();
    error InvoiceIsCancelled();
    error PayerMismatch();
    error BadMerchantSignature();
    error BadPayerSignature();
    error AuthorizationExpired();
    error FeeExceedsApprovedMax();
    error FeeRecipientMissing();
    error SpendingCapNotSet();
    error SpendingCapExceeded();
    error TransferFailed();
    error FeeOnTransferDetected();
    error Reentrant();
    error OnlyMerchantCanCancel();
    error InvoiceExpiryTooFar();
    error CapWindowTooLong();

    // ------------------------------------------------------------- EIP-712
    bytes32 private constant INVOICE_TYPEHASH = keccak256(
        "Invoice(address merchant,address payer,address token,uint256 amount,uint256 feeAmount,address feeRecipient,uint256 expiry,uint256 nonce,bytes32 memoHash)"
    );
    bytes32 private constant PAYER_AUTH_TYPEHASH =
        keccak256("PayerAuthorization(bytes32 invoiceId,uint256 maxFee,uint256 authDeadline)");
    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");

    function domainSeparator() public view returns (bytes32) {
        // Recomputed with the live chainId so signatures cannot replay across
        // chains or after a fork that changes chainId.
        return keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256(bytes("DMartPayGuard")),
                keccak256(bytes("1")),
                block.chainid,
                address(this)
            )
        );
    }

    function invoiceIdOf(Invoice calldata inv) public pure returns (bytes32) {
        return keccak256(
            abi.encode(
                INVOICE_TYPEHASH,
                inv.merchant,
                inv.payer,
                inv.token,
                inv.amount,
                inv.feeAmount,
                inv.feeRecipient,
                inv.expiry,
                inv.nonce,
                inv.memoHash
            )
        );
    }

    function invoiceDigest(Invoice calldata inv) public view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(), invoiceIdOf(inv)));
    }

    function payerAuthDigest(bytes32 invoiceId, uint256 maxFee, uint256 authDeadline)
        public
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(abi.encode(PAYER_AUTH_TYPEHASH, invoiceId, maxFee, authDeadline));
        return keccak256(abi.encodePacked("\x19\x01", domainSeparator(), structHash));
    }

    // ------------------------------------------------------------- lifecycle
    constructor(address guardian_) {
        owner = msg.sender;
        guardian = guardian_;
        emit GuardianSet(guardian_);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier nonReentrant() {
        if (_reentrancyLock != 1) revert Reentrant();
        _reentrancyLock = 2;
        _;
        _reentrancyLock = 1;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(owner, newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert NotPendingOwner();
        emit OwnershipTransferred(owner, msg.sender);
        owner = msg.sender;
        pendingOwner = address(0);
    }

    function setGuardian(address guardian_) external onlyOwner {
        guardian = guardian_;
        emit GuardianSet(guardian_);
    }

    /// @notice Emergency stop. Guardian or owner may pause; only owner unpauses.
    ///         Pausing never moves funds and never blocks cap revocation.
    function pause() external {
        if (msg.sender != owner && msg.sender != guardian) revert NotGuardianOrOwner();
        paused = true;
        emit Paused(msg.sender);
    }

    function unpause() external onlyOwner {
        paused = false;
        emit Unpaused(msg.sender);
    }

    function setTokenAllowlisted(address token, bool allowed) external onlyOwner {
        if (token == address(0)) revert ZeroAddress();
        tokenAllowlisted[token] = allowed;
        emit TokenAllowlistSet(token, allowed);
    }

    // ---------------------------------------------------------- payer policy
    /// @notice Payer sets a per-token session spending cap. cap = 0 blocks all
    ///         payments in that token (fail closed). Changing the cap resets
    ///         the window so a lowered cap takes effect immediately.
    function setSpendingCap(address token, uint256 cap, uint256 windowSeconds) external {
        if (token == address(0)) revert ZeroAddress();
        if (windowSeconds > MAX_CAP_WINDOW) revert CapWindowTooLong();
        spendingCaps[msg.sender][token] = SpendingCap({
            cap: cap,
            windowSeconds: windowSeconds,
            windowStart: block.timestamp,
            spentInWindow: 0
        });
        emit SpendingCapSet(msg.sender, token, cap, windowSeconds);
    }

    function remainingCap(address payer, address token) public view returns (uint256) {
        SpendingCap storage c = spendingCaps[payer][token];
        if (c.cap == 0) return 0;
        if (_windowExpired(c)) return c.cap;
        return c.cap > c.spentInWindow ? c.cap - c.spentInWindow : 0;
    }

    function _windowExpired(SpendingCap storage c) private view returns (bool) {
        return c.windowSeconds == 0 || block.timestamp >= c.windowStart + c.windowSeconds;
    }

    // -------------------------------------------------------------- invoices
    /// @notice Merchant cancels an unpaid invoice (e.g. QR printed in error).
    function cancelInvoice(Invoice calldata inv) external {
        if (msg.sender != inv.merchant) revert OnlyMerchantCanCancel();
        bytes32 id = invoiceIdOf(inv);
        invoiceCancelled[id] = true;
        emit InvoiceCancelled(id, inv.merchant);
    }

    /// @notice Payer pays directly. maxFee is the payer-approved ceiling for
    ///         the stablecoin fee deduction; 0 means "sponsored, charge me 0".
    function payInvoice(Invoice calldata inv, bytes calldata merchantSig, uint256 maxFee)
        external
        nonReentrant
        returns (bytes32 receiptHash)
    {
        return _pay(inv, merchantSig, msg.sender, maxFee);
    }

    /// @notice Relayer submits on the payer's behalf (payer may hold no native
    ///         gas). Requires the payer's EIP-712 authorization binding the
    ///         exact invoiceId, the max fee they accept, and a deadline.
    function payInvoiceFor(
        Invoice calldata inv,
        bytes calldata merchantSig,
        bytes calldata payerSig,
        uint256 maxFee,
        uint256 authDeadline
    ) external nonReentrant returns (bytes32 receiptHash) {
        if (block.timestamp > authDeadline) revert AuthorizationExpired();
        if (inv.payer == address(0)) revert PayerMismatch(); // relayer path needs a named payer
        bytes32 id = invoiceIdOf(inv);
        address signer = _recover(payerAuthDigest(id, maxFee, authDeadline), payerSig);
        if (signer != inv.payer) revert BadPayerSignature();
        return _pay(inv, merchantSig, inv.payer, maxFee);
    }

    function _pay(Invoice calldata inv, bytes calldata merchantSig, address payer, uint256 maxFee)
        private
        returns (bytes32 receiptHash)
    {
        if (paused) revert PausedError();
        if (inv.merchant == address(0) || inv.token == address(0)) revert ZeroAddress();
        if (!tokenAllowlisted[inv.token]) revert TokenNotAllowlisted();
        if (inv.amount == 0) revert AmountZero();
        if (block.timestamp > inv.expiry) revert InvoiceExpired();
        if (inv.expiry > block.timestamp + MAX_INVOICE_VALIDITY) revert InvoiceExpiryTooFar();
        if (inv.payer != address(0) && inv.payer != payer) revert PayerMismatch();
        if (inv.feeAmount > maxFee) revert FeeExceedsApprovedMax();
        if (inv.feeAmount > 0 && inv.feeRecipient == address(0)) revert FeeRecipientMissing();

        bytes32 id = invoiceIdOf(inv);
        if (invoiceUsed[id]) revert InvoiceAlreadyUsed();
        if (invoiceCancelled[id]) revert InvoiceIsCancelled();

        // Merchant signature binds every invoice field: recipient, payer,
        // token, amount, fee, expiry, nonce and memo. Tampering with any
        // field (e.g. swapping the merchant in a QR code) breaks recovery.
        if (_recover(invoiceDigest(inv), merchantSig) != inv.merchant) revert BadMerchantSignature();

        // Spending cap: amount + fee both count against the payer's cap.
        SpendingCap storage c = spendingCaps[payer][inv.token];
        if (c.cap == 0) revert SpendingCapNotSet();
        if (_windowExpired(c)) {
            c.windowStart = block.timestamp;
            c.spentInWindow = 0;
        }
        uint256 total = inv.amount + inv.feeAmount;
        if (c.spentInWindow + total > c.cap) revert SpendingCapExceeded();

        // Effects before interactions.
        invoiceUsed[id] = true;
        c.spentInWindow += total;

        // Interactions, with balance-delta checks so fee-on-transfer or
        // rebasing tokens cannot silently short-change the merchant.
        uint256 merchantBefore = _balanceOf(inv.token, inv.merchant);
        _transferFrom(inv.token, payer, inv.merchant, inv.amount);
        if (_balanceOf(inv.token, inv.merchant) - merchantBefore != inv.amount) {
            revert FeeOnTransferDetected();
        }
        if (inv.feeAmount > 0) {
            uint256 feeBefore = _balanceOf(inv.token, inv.feeRecipient);
            _transferFrom(inv.token, payer, inv.feeRecipient, inv.feeAmount);
            if (_balanceOf(inv.token, inv.feeRecipient) - feeBefore != inv.feeAmount) {
                revert FeeOnTransferDetected();
            }
        }

        // Deterministic (no timestamp): anyone holding the invoice + payer
        // can recompute the receipt and compare with the stored record.
        receiptHash = receiptHashOf(inv, payer);
        receiptOf[id] = receiptHash;
        emit PaymentReceipt(id, receiptHash, payer, inv.merchant, inv.token, inv.amount, inv.feeAmount);
    }

    /// @notice Verify a receipt hash against the stored record for an invoice.
    function verifyReceipt(bytes32 invoiceId, bytes32 receiptHash) external view returns (bool) {
        return receiptHash != bytes32(0) && receiptOf[invoiceId] == receiptHash;
    }

    /// @notice Recompute the receipt hash from the invoice fields + payer.
    function receiptHashOf(Invoice calldata inv, address payer) public view returns (bytes32) {
        return keccak256(
            abi.encode(
                invoiceIdOf(inv), payer, inv.merchant, inv.token, inv.amount, inv.feeAmount, block.chainid
            )
        );
    }

    /// @notice Full receipt check: recomputed hash must match the presented
    ///         hash AND the stored record, so a forged receipt for an unpaid
    ///         or differently-paid invoice fails.
    function verifyReceiptFor(Invoice calldata inv, address payer, bytes32 receiptHash)
        external
        view
        returns (bool)
    {
        return receiptHash != bytes32(0) && receiptHash == receiptHashOf(inv, payer)
            && receiptOf[invoiceIdOf(inv)] == receiptHash;
    }

    // ----------------------------------------------------------------- utils
    function _recover(bytes32 digest, bytes calldata sig) private pure returns (address) {
        if (sig.length != 65) return address(0);
        bytes32 r;
        bytes32 s;
        uint8 v;
        assembly {
            r := calldataload(sig.offset)
            s := calldataload(add(sig.offset, 32))
            v := byte(0, calldataload(add(sig.offset, 64)))
        }
        if (v != 27 && v != 28) return address(0);
        // Reject malleable (high-s) signatures.
        if (uint256(s) > 0x7FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF5D576E7357A4501DDFE92F46681B20A0) {
            return address(0);
        }
        return ecrecover(digest, v, r, s);
    }

    function _balanceOf(address token, address account) private view returns (uint256) {
        (bool ok, bytes memory data) =
            token.staticcall(abi.encodeWithSignature("balanceOf(address)", account));
        if (!ok || data.length != 32) revert TransferFailed();
        return abi.decode(data, (uint256));
    }

    function _transferFrom(address token, address from, address to, uint256 amount) private {
        (bool ok, bytes memory data) =
            token.call(abi.encodeWithSignature("transferFrom(address,address,uint256)", from, to, amount));
        // Accept tokens that return true or return nothing (legacy); reject
        // false and any malformed returndata length.
        if (!ok || (data.length != 0 && data.length != 32)) revert TransferFailed();
        if (data.length == 32 && !abi.decode(data, (bool))) revert TransferFailed();
    }
}
