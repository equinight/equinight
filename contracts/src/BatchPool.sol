// SPDX-License-Identifier: MIT
pragma solidity 0.8.30;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ClearingMath} from "./ClearingMath.sol";
import {SessionClock} from "./SessionClock.sol";
import {OracleAdapter} from "./OracleAdapter.sol";

/// @title A stock token pool that trades in sealed batches while the main stock session is closed
/// @notice Not audited by a third party. On mainnet it only deploys as a pilot: a fixed list of wallets and small hard caps. Outside the main session orders are sealed, revealed together and filled at
/// one price. During the main session it is an ordinary constant-product pool.
///
/// Time is cut into fixed epochs: a commit window, then a reveal window. A commit shows only a bond. The bond caps the
/// order size (size <= bond / bondBps), comes back on reveal and goes to the liquidity providers if the order is never revealed.
/// An epoch holds 50 orders. When it is full, a bond at least a tenth bigger takes the place of the smallest one, which is
/// paid back at once, so filling an epoch with tiny orders doesn't keep others out. In a full epoch a tenth of every opened
/// bond stays with the pool, so holding places that others want is never free.
/// Everything moves between balances held here, so settling makes no token transfer and no trader can make it fail.
///
/// The issuer of a real stock token can pause transfers, block an address and burn anyone's balance. If tokens held here
/// disappear, everything that brings in new money stops; leaving stays possible, and each token can be withdrawn alone.
contract BatchPool is Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;

    struct Config {
        uint32 epoch; // seconds
        uint32 commitWindow; // seconds, the rest of the epoch is for reveals
        uint32 priceWait; // how late the outside price may be before an epoch is cancelled
        uint16 feeBps; // on each side of a batch fill, kept by the pool
        uint16 swapFeeBps; // on swaps in the main session
        uint16 bandBps; // how far the batch price may be from the outside price
        uint16 bondBps; // bond per dollar of order size
        uint96 minOrder; // smallest order, in quote units
        uint128 capStock; // most stock held here for everyone together; zero is no cap
        uint128 capQuote;
    }

    struct Account {
        uint128 stock;
        uint128 quote;
    }

    struct Order {
        address trader;
        bool buy;
        uint128 qty; // stock
        uint128 limit; // all in, fee included
        uint128 filled; // stock, known after settling
    }

    enum Status { None, Active, Settled, Cancelled }

    struct Epoch {
        Status status;
        uint16 commits;
        uint128 bonds; // bonds of orders not revealed yet, plus what a full epoch keeps
        uint128 price;
        uint128 outside;
        uint128 sizePrice; // pool price at the first commit, used to measure order sizes for the whole epoch
    }

    struct Slot {
        address trader;
        uint96 bond;
        bytes32 key;
    }

    uint256 public constant MAX_ORDERS = 50;
    uint256 private constant BPS = 10_000;
    uint256 private constant SCALE = ClearingMath.SCALE;
    uint256 private constant CAP = 1 << 110; // of either token held here
    uint256 private constant MAX_LIMIT = 1 << 112;
    uint256 private constant FULL_FEE = 10; // one tenth of the bond, only in a full epoch
    uint256 private constant LOCKED_ORDERS = 10; // the first deposit leaves this many smallest orders' worth behind for good
    uint256 private constant MAX_BEHIND = 2; // epochs the oldest open batch may be behind before new commits wait for it

    uint256 public constant PILOT_STOCK = 20e18; // no mainnet deployment can set higher caps than these
    uint256 public constant PILOT_QUOTE = 2_000e6;
    uint256 public constant PILOT_WALLETS = 5;

    IERC20 public immutable stock;
    IERC20 public immutable quote;
    SessionClock public immutable clock;
    OracleAdapter public immutable oracle;
    uint256 public immutable epochLength;
    uint256 public immutable commitWindow;
    uint256 public immutable priceWait;
    uint256 public immutable feeBps;
    uint256 public immutable swapFeeBps;
    uint256 public immutable bandBps;
    uint256 public immutable bondBps;
    uint256 public immutable minOrder;
    uint256 public immutable capStock;
    uint256 public immutable capQuote;
    bool public immutable membersOnly;

    uint256 public reserveStock;
    uint256 public reserveQuote;
    uint256 public totalShares;
    uint256 public heldStock; // what this contract owes to everyone: balances, locked orders and the pool
    uint256 public heldQuote;
    bool public paused; // stops new commits, swaps and deposits of liquidity; never reveals, settling or withdrawals

    mapping(address => bool) public member; // set once, in the constructor
    mapping(address => uint256) public shares;
    mapping(address => Account) public accounts;
    mapping(uint256 id => Epoch) public epochs;
    mapping(uint256 id => Order[]) private _orders;
    mapping(bytes32 key => uint256) private _bonds;
    mapping(uint256 id => Slot[]) private _slots;
    uint256[] public queue; // epochs with at least one commit, oldest first
    uint256 public settled; // how many of them are done

    event Deposited(address indexed user, uint256 stock, uint256 quote);
    event Withdrawn(address indexed user, uint256 stock, uint256 quote);
    event Committed(uint256 indexed epoch, address indexed trader, bytes32 seal, uint256 bond);
    event Outbid(uint256 indexed epoch, address indexed trader, uint256 bond);
    event Revealed(uint256 indexed epoch, address indexed trader, uint256 index, bool buy, uint256 qty, uint256 limit);
    event Filled(uint256 indexed epoch, address indexed trader, uint256 index, bool buy, uint256 qty, uint256 quote);
    event Settled(uint256 indexed epoch, uint256 price, uint256 outside, uint256 bought, uint256 sold, uint256 fees, uint256 lostBonds);
    event Cancelled(uint256 indexed epoch, uint256 lostBonds);
    event Swapped(address indexed trader, bool buy, uint256 amountIn, uint256 amountOut);
    event LiquidityAdded(address indexed provider, uint256 stock, uint256 quote, uint256 shares);
    event LiquidityRemoved(address indexed provider, uint256 stock, uint256 quote, uint256 shares);
    event PausedSet(bool paused);

    error PilotOnly();
    error NotMember();
    error OverCap();
    error TokensMissing();
    error BadConfig();
    error BadAmount();
    error IsPaused();
    error NotEnough();
    error WrongPhase();
    error MainSessionOpen();
    error MainSessionClosed();
    error EpochFull();
    error AlreadyCommitted();
    error PriceMoved();
    error NoCommit();
    error OrderTooSmall();
    error BondTooSmall();
    error NothingToSettle();
    error WaitingForPrice();
    error BatchPending();
    error Slippage();
    error Expired();

    constructor(IERC20 stock_, IERC20 quote_, SessionClock clock_, OracleAdapter oracle_, Config memory c, address owner_, address[] memory members) Ownable(owner_) {
        if (block.chainid != 46630 && block.chainid != 31337) {
            if (members.length == 0 || members.length > PILOT_WALLETS || c.capStock == 0 || c.capStock > PILOT_STOCK || c.capQuote == 0 || c.capQuote > PILOT_QUOTE) revert PilotOnly();
            if (address(oracle_.guard()) == address(0) || address(oracle_.stock()) != address(stock_)) revert PilotOnly();
        }
        membersOnly = members.length != 0;
        for (uint256 i; i < members.length; ++i) member[members[i]] = true;
        capStock = c.capStock == 0 ? CAP : c.capStock;
        capQuote = c.capQuote == 0 ? CAP : c.capQuote;
        if (IERC20Metadata(address(stock_)).decimals() != 18 || IERC20Metadata(address(quote_)).decimals() != 6) revert BadConfig();
        if (c.commitWindow == 0 || c.commitWindow >= c.epoch || c.epoch > 1 days || c.priceWait == 0) revert BadConfig();
        // A round without a price must take long enough to close that new rounds stop, or liquidity could stay locked. See commit.
        if (c.priceWait + oracle_.MAX_AGE() < MAX_BEHIND * c.epoch + c.commitWindow || c.priceWait > 1 days) revert BadConfig();
        if (c.feeBps == 0 || c.feeBps > 100 || c.swapFeeBps == 0 || c.swapFeeBps > 100) revert BadConfig();
        if (c.bandBps == 0 || c.bandBps > 2000 || c.bondBps == 0 || c.bondBps > BPS || c.minOrder == 0) revert BadConfig();
        (stock, quote, clock, oracle) = (stock_, quote_, clock_, oracle_);
        (epochLength, commitWindow, priceWait, feeBps) = (c.epoch, c.commitWindow, c.priceWait, c.feeBps);
        (swapFeeBps, bandBps, bondBps, minOrder) = (c.swapFeeBps, c.bandBps, c.bondBps, c.minOrder);
    }

    // ---------------------------------------------------------------- balances

    function deposit(uint256 stockAmount, uint256 quoteAmount) external nonReentrant {
        if (stockAmount == 0 && quoteAmount == 0) revert BadAmount();
        if (membersOnly && !member[msg.sender]) revert NotMember();
        _whole();
        if (stockAmount != 0) _pull(stock, stockAmount);
        if (quoteAmount != 0) _pull(quote, quoteAmount);
        (heldStock, heldQuote) = (heldStock + stockAmount, heldQuote + quoteAmount);
        if (heldStock > capStock || heldQuote > capQuote) revert OverCap();
        _credit(msg.sender, stockAmount, quoteAmount);
        emit Deposited(msg.sender, stockAmount, quoteAmount);
    }

    function withdraw(uint256 stockAmount, uint256 quoteAmount) external nonReentrant {
        _debit(msg.sender, stockAmount, quoteAmount);
        (heldStock, heldQuote) = (heldStock - stockAmount, heldQuote - quoteAmount);
        if (stockAmount != 0) stock.safeTransfer(msg.sender, stockAmount);
        if (quoteAmount != 0) quote.safeTransfer(msg.sender, quoteAmount);
        emit Withdrawn(msg.sender, stockAmount, quoteAmount);
    }

    // ---------------------------------------------------------------- batches

    /// @param id the epoch the seal was made for; a transaction that lands later is refused instead of costing the bond
    /// @param seal sealOf(id, you, buy, qty, limit, salt)
    /// @param maxPrice highest pool price at which the bond still covers the order size
    function commit(uint256 id, bytes32 seal, uint256 bond, uint256 maxPrice) external {
        if (paused) revert IsPaused();
        _whole();
        uint256 start = id * epochLength;
        if (id != currentEpoch() || block.timestamp >= start + commitWindow) revert WrongPhase();
        if (clock.overlaps(start, start + epochLength)) revert MainSessionOpen();
        if (totalShares == 0) revert NotEnough();
        // Without this, steady orders during a price outage would keep a batch open, and liquidity locked, for as long as it lasts.
        if (settled != queue.length && queue[settled] + MAX_BEHIND < id) revert BatchPending();
        if (bond > type(uint96).max) revert BadAmount();
        if (bond * BPS < minOrder * bondBps) revert BondTooSmall();
        Epoch storage e = epochs[id];
        uint256 sizePrice = e.commits == 0 ? spot() : e.sizePrice;
        if (sizePrice > maxPrice) revert PriceMoved();
        bytes32 key = keccak256(abi.encode(id, msg.sender, seal));
        if (_bonds[key] != 0) revert AlreadyCommitted();
        _debit(msg.sender, 0, bond);
        _bonds[key] = bond;
        if (e.commits == 0) {
            e.status = Status.Active;
            e.sizePrice = uint128(sizePrice);
            queue.push(id);
        }
        if (e.commits == MAX_ORDERS) {
            _outbid(e, id, Slot(msg.sender, uint96(bond), key));
        } else {
            ++e.commits;
            _slots[id].push(Slot(msg.sender, uint96(bond), key));
        }
        e.bonds += uint128(bond);
        emit Committed(id, msg.sender, seal, bond);
    }

    /// @dev Gives the place of the smallest bond to a clearly bigger one and pays the smallest back.
    function _outbid(Epoch storage e, uint256 id, Slot memory next) private {
        Slot[] storage list = _slots[id];
        uint256 at;
        uint256 least = type(uint256).max;
        for (uint256 i; i < MAX_ORDERS; ++i) {
            uint256 b = list[i].bond;
            if (b < least) (at, least) = (i, b);
        }
        if (uint256(next.bond) * 10 < least * 11) revert EpochFull();
        Slot memory old = list[at];
        list[at] = next;
        delete _bonds[old.key];
        e.bonds -= uint128(least);
        _credit(old.trader, 0, least);
        emit Outbid(id, old.trader, least);
    }

    /// @notice Opens a sealed order and locks what it can cost. Needs the money in your balance here.
    function reveal(bool buy, uint256 qty, uint256 limit, bytes32 salt) external {
        uint256 id = currentEpoch();
        if (block.timestamp < id * epochLength + commitWindow) revert WrongPhase();
        bytes32 key = keccak256(abi.encode(id, msg.sender, sealOf(id, msg.sender, buy, qty, limit, salt)));
        uint256 bond = _bonds[key];
        if (bond == 0) revert NoCommit();
        if (qty == 0 || qty > CAP || limit == 0 || limit > MAX_LIMIT || _inner(buy, limit) == 0) revert BadAmount();
        // Size is measured at the limit or the pool price, whichever is higher, so a low sell limit can't hide a big order.
        // The pool price is the one from the first commit: an older batch settling in between can't make a bond too small.
        uint256 value = Math.mulDiv(qty, Math.max(limit, epochs[id].sizePrice), SCALE, Math.Rounding.Ceil);
        if (value < minOrder) revert OrderTooSmall();
        if (value * bondBps > bond * BPS) revert BondTooSmall();
        delete _bonds[key];
        uint256 back = epochs[id].commits == MAX_ORDERS ? bond - Math.ceilDiv(bond, FULL_FEE) : bond;
        epochs[id].bonds -= uint128(back);
        _credit(msg.sender, 0, back);
        if (buy) _debit(msg.sender, 0, _lock(qty, limit));
        else _debit(msg.sender, qty, 0);
        emit Revealed(id, msg.sender, _orders[id].length, buy, qty, limit);
        _orders[id].push(Order(msg.sender, buy, uint128(qty), uint128(limit), 0));
    }

    /// @notice Settles the oldest open epoch. Anyone can call it and the caller has no choice that changes the result.
    function settle() external {
        if (settled == queue.length) revert NothingToSettle();
        uint256 id = queue[settled];
        uint256 end = (id + 1) * epochLength;
        if (block.timestamp < end) revert WrongPhase();
        Epoch storage e = epochs[id];
        uint256 lost = e.bonds;
        // Nobody pays for tokens that are no longer here.
        if (_orders[id].length == 0 || !whole()) return _close(e, id, lost);
        (bool found, uint256 outside, uint256 at) = oracle.firstAtOrAfter(end);
        if (!found || at > end + priceWait) {
            if (block.timestamp <= end + priceWait + oracle.MAX_AGE()) revert WaitingForPrice();
            return _close(e, id, lost); // no price came in time: everyone gets their order money back
        }
        ++settled;
        e.bonds = 0;
        e.status = Status.Settled;
        e.outside = uint128(outside);
        _fill(e, id, outside, lost);
    }

    function _close(Epoch storage e, uint256 id, uint256 lost) private {
        ++settled;
        e.bonds = 0;
        e.status = Status.Cancelled;
        reserveQuote += lost;
        Order[] storage list = _orders[id];
        for (uint256 i; i < list.length; ++i) {
            Order memory o = list[i];
            if (o.buy) _credit(o.trader, 0, _lock(o.qty, o.limit));
            else _credit(o.trader, o.qty, 0);
        }
        emit Cancelled(id, lost);
    }

    function _fill(Epoch storage e, uint256 id, uint256 outside, uint256 lost) private {
        Order[] storage list = _orders[id];
        uint256 n = list.length;
        uint256[] memory limit = new uint256[](n);
        uint256[] memory qty = new uint256[](n);
        bool[] memory buy = new bool[](n);
        for (uint256 i; i < n; ++i) {
            Order storage o = list[i];
            (limit[i], qty[i], buy[i]) = (_inner(o.buy, o.limit), o.qty, o.buy);
        }
        uint256 lo = Math.max(1, outside * (BPS - bandBps) / BPS);
        ClearingMath.Result memory r = ClearingMath.clear(limit, qty, buy, reserveStock, reserveQuote, lo, outside * (BPS + bandBps) / BPS);
        e.price = uint128(r.price);

        uint256 bought; // stock to buyers
        uint256 sold; // stock from sellers
        uint256 paid; // quote from buyers
        uint256 got; // quote to sellers
        for (uint256 i; i < n; ++i) {
            Order storage o = list[i];
            address who = o.trader;
            uint256 fill;
            if (buy[i]) {
                uint256 cost;
                if (limit[i] >= r.price) {
                    fill = Math.mulDiv(qty[i], r.bidFill, r.bidQty);
                    // One rounding for price and fee together, so the cost never passes the locked amount.
                    cost = Math.mulDiv(fill * (BPS + feeBps), r.price, SCALE * BPS, Math.Rounding.Ceil);
                }
                (bought, paid) = (bought + fill, paid + cost);
                _credit(who, fill, _lock(qty[i], o.limit) - cost);
                if (fill != 0) emit Filled(id, who, i, true, fill, cost);
            } else {
                uint256 income;
                if (limit[i] <= r.price) {
                    fill = Math.mulDiv(qty[i], r.askFill, r.askQty);
                    income = Math.mulDiv(fill * (BPS - feeBps), r.price, SCALE * BPS);
                }
                (sold, got) = (sold + fill, got + income);
                _credit(who, qty[i] - fill, income);
                if (fill != 0) emit Filled(id, who, i, false, fill, income);
            }
            o.filled = uint128(fill);
        }
        reserveStock = reserveStock + sold - bought;
        reserveQuote = reserveQuote + paid - got + lost;
        emit Settled(id, r.price, outside, bought, sold, Math.mulDiv((bought + sold) * feeBps, r.price, SCALE * BPS), lost);
    }

    // ---------------------------------------------------------------- main session

    /// @notice Ordinary swap, only while the main session is open and every batch is settled.
    function swap(bool buy, uint256 amountIn, uint256 minOut, uint256 deadline) external returns (uint256 out) {
        if (paused) revert IsPaused();
        _whole();
        if (block.timestamp > deadline) revert Expired();
        if (!clock.isMainOpen()) revert MainSessionClosed();
        if (address(oracle.guard()) != address(0) && oracle.stock().oraclePaused()) revert IsPaused(); // a split or dividend is being applied
        if (settled != queue.length) revert BatchPending();
        if (amountIn == 0) revert BadAmount();
        (uint256 rIn, uint256 rOut) = buy ? (reserveQuote, reserveStock) : (reserveStock, reserveQuote);
        uint256 net = amountIn * (BPS - swapFeeBps);
        out = net * rOut / (rIn * BPS + net);
        if (out == 0 || out < minOut) revert Slippage();
        if (buy) {
            _debit(msg.sender, 0, amountIn);
            (reserveQuote, reserveStock) = (rIn + amountIn, rOut - out);
            _credit(msg.sender, out, 0);
        } else {
            _debit(msg.sender, amountIn, 0);
            (reserveStock, reserveQuote) = (rIn + amountIn, rOut - out);
            _credit(msg.sender, 0, out);
        }
        emit Swapped(msg.sender, buy, amountIn, out);
    }

    // ---------------------------------------------------------------- liquidity

    /// @notice Liquidity can move while no revealed order is waiting: the commit window, or any time nothing is open.
    function liquidityOpen() public view returns (bool) {
        uint256 open = queue.length - settled;
        if (open == 0) return true;
        uint256 id = currentEpoch();
        return open == 1 && queue[settled] == id && block.timestamp < id * epochLength + commitWindow;
    }

    /// @param stockMax most stock to use from your balance; the pool's ratio decides the rest
    function addLiquidity(uint256 stockMax, uint256 quoteMax, uint256 minShares) external returns (uint256 got) {
        if (paused) revert IsPaused();
        _whole();
        if (!liquidityOpen()) revert BatchPending();
        (uint256 x, uint256 y, uint256 total) = (reserveStock, reserveQuote, totalShares);
        uint256 dx = stockMax;
        uint256 dy = quoteMax;
        if (total == 0) {
            // Enough stays behind that a pool everyone left still has a sane price for the next provider.
            uint256 stays = minOrder * LOCKED_ORDERS;
            if (dx > CAP || dy > CAP || dy < stays * 10) revert BadAmount();
            got = Math.sqrt(dx * dy);
            uint256 locked = Math.mulDiv(got, stays, dy, Math.Rounding.Ceil);
            if (locked < 1000) revert BadAmount();
            got -= locked;
            totalShares = locked;
            shares[address(0)] = locked;
        } else {
            got = Math.min(Math.mulDiv(dx, total, x), Math.mulDiv(dy, total, y));
            dx = Math.mulDiv(got, x, total, Math.Rounding.Ceil);
            dy = Math.mulDiv(got, y, total, Math.Rounding.Ceil);
        }
        if (got == 0) revert BadAmount();
        if (got < minShares) revert Slippage();
        _debit(msg.sender, dx, dy);
        (reserveStock, reserveQuote) = (x + dx, y + dy);
        totalShares += got;
        shares[msg.sender] += got;
        emit LiquidityAdded(msg.sender, dx, dy, got);
    }

    function removeLiquidity(uint256 amount, uint256 minStock, uint256 minQuote) external returns (uint256 dx, uint256 dy) {
        if (!liquidityOpen()) revert BatchPending();
        if (amount == 0) revert BadAmount();
        if (shares[msg.sender] < amount) revert NotEnough();
        dx = Math.mulDiv(amount, reserveStock, totalShares);
        dy = Math.mulDiv(amount, reserveQuote, totalShares);
        if (dx < minStock || dy < minQuote) revert Slippage();
        shares[msg.sender] -= amount;
        totalShares -= amount;
        reserveStock -= dx;
        reserveQuote -= dy;
        _credit(msg.sender, dx, dy);
        emit LiquidityRemoved(msg.sender, dx, dy, amount);
    }

    function setPaused(bool on) external onlyOwner {
        paused = on;
        emit PausedSet(on);
    }

    // ---------------------------------------------------------------- views

    /// @notice Smallest bond that still gets a place in an epoch; zero while there is room.
    function placePrice(uint256 id) external view returns (uint256) {
        if (epochs[id].commits < MAX_ORDERS) return 0;
        Slot[] storage list = _slots[id];
        uint256 least = type(uint256).max;
        for (uint256 i; i < MAX_ORDERS; ++i) least = Math.min(least, list[i].bond);
        return Math.ceilDiv(least * 11, 10);
    }

    /// @notice Whether every token this contract owes is really here.
    function whole() public view returns (bool) {
        return _has(stock, heldStock) && _has(quote, heldQuote);
    }

    /// @dev A token that stops answering counts as missing, so it can never block settling.
    function _has(IERC20 token, uint256 amount) private view returns (bool) {
        try token.balanceOf(address(this)) returns (uint256 b) {
            return b >= amount;
        } catch {
            return false;
        }
    }

    function currentEpoch() public view returns (uint256) {
        return block.timestamp / epochLength;
    }

    function spot() public view returns (uint256) {
        return reserveStock == 0 ? 0 : reserveQuote * SCALE / reserveStock;
    }

    function sealOf(uint256 id, address trader, bool buy, uint256 qty, uint256 limit, bytes32 salt) public view returns (bytes32) {
        return keccak256(abi.encode(block.chainid, address(this), id, trader, buy, qty, limit, salt));
    }

    function bondOf(uint256 id, address trader, bytes32 seal) external view returns (uint256) {
        return _bonds[keccak256(abi.encode(id, trader, seal))];
    }

    function ordersOf(uint256 id) external view returns (Order[] memory) {
        return _orders[id];
    }

    function queueLength() external view returns (uint256) {
        return queue.length;
    }

    // ---------------------------------------------------------------- internals

    /// @dev The limit before the fee: what the shared price itself may be.
    function _inner(bool buy, uint256 limit) private view returns (uint256) {
        return buy ? limit * BPS / (BPS + feeBps) : Math.ceilDiv(limit * BPS, BPS - feeBps);
    }

    function _lock(uint256 qty, uint256 limit) private pure returns (uint256) {
        return Math.mulDiv(qty, limit, SCALE, Math.Rounding.Ceil);
    }

    function _pull(IERC20 token, uint256 amount) private {
        uint256 had = token.balanceOf(address(this));
        token.safeTransferFrom(msg.sender, address(this), amount);
        uint256 has = token.balanceOf(address(this));
        if (has - had != amount || has > CAP) revert BadAmount();
    }

    /// @dev Tokens can vanish from here without a transfer: the issuer of the stock can burn them.
    function _whole() private view {
        if (!whole()) revert TokensMissing();
    }

    function _credit(address who, uint256 s, uint256 q) private {
        Account storage a = accounts[who];
        a.stock += uint128(s);
        a.quote += uint128(q);
    }

    function _debit(address who, uint256 s, uint256 q) private {
        Account storage a = accounts[who];
        if (a.stock < s || a.quote < q) revert NotEnough();
        unchecked {
            a.stock -= uint128(s);
            a.quote -= uint128(q);
        }
    }
}
