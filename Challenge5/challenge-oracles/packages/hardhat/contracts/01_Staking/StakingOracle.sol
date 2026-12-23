// SPDX-License-Identifier: MIT
pragma solidity >=0.8.0 <0.9.0;

import { ORA } from "./OracleToken.sol";
import { StatisticsUtils } from "../utils/StatisticsUtils.sol";

contract StakingOracle {
    using StatisticsUtils for uint256[];

    /////////////////
    /// Errors //////
    /////////////////

    error NodeNotRegistered();
    error InsufficientStake();
    error NodeAlreadyRegistered();
    error NoRewardsAvailable();
    error OnlyPastBucketsAllowed();
    error NodeAlreadySlashed();
    error AlreadyReportedInCurrentBucket();
    error NotDeviated();
    error WaitingPeriodNotOver();
    error InvalidPrice();
    error IndexOutOfBounds();
    error NodeNotAtGivenIndex();
    error TransferFailed();
    error MedianNotRecorded();
    error BucketMedianAlreadyRecorded();
    error NodeDidNotReport();

    //////////////////////
    /// State Variables //
    //////////////////////

    ORA public oracleToken;

    struct OracleNode {
        uint256 stakedAmount;
        uint256 lastReportedBucket;
        uint256 reportCount;
        uint256 claimedReportCount;
        uint256 firstBucket; // bucket when node registered
        bool active;
    }

    struct BlockBucket {
        mapping(address => bool) slashedOffenses;
        address[] reporters;
        uint256[] prices;
        uint256 medianPrice;
    }

    mapping(address => OracleNode) public nodes;
    mapping(uint256 => BlockBucket) public blockBuckets; // one bucket per 24 blocks
    address[] public nodeAddresses;

    uint256 public constant MINIMUM_STAKE = 100 ether;
    uint256 public constant BUCKET_WINDOW = 24; // 24 blocks
    uint256 public constant SLASHER_REWARD_PERCENTAGE = 10;
    uint256 public constant REWARD_PER_REPORT = 1 ether; // ORA Token reward per report
    uint256 public constant INACTIVITY_PENALTY = 1 ether;
    uint256 public constant MISREPORT_PENALTY = 100 ether;
    uint256 public constant MAX_DEVIATION_BPS = 1000; // 10% default threshold
    uint256 public constant WAITING_PERIOD = 2; // 2 buckets after last report before exit allowed

    ////////////////
    /// Events /////
    ////////////////

    event NodeRegistered(address indexed node, uint256 stakedAmount);
    event PriceReported(address indexed node, uint256 price, uint256 bucketNumber);
    event BucketMedianRecorded(uint256 indexed bucketNumber, uint256 medianPrice);
    event NodeSlashed(address indexed node, uint256 amount);
    event NodeRewarded(address indexed node, uint256 amount);
    event StakeAdded(address indexed node, uint256 amount);
    event NodeExited(address indexed node, uint256 amount);

    ///////////////////
    /// Modifiers /////
    ///////////////////

    modifier onlyNode() {
        if (nodes[msg.sender].active == false) revert NodeNotRegistered();
        _;
    }

    ///////////////////
    /// Constructor ///
    ///////////////////

    constructor(address oraTokenAddress) {
        oracleToken = ORA(payable(oraTokenAddress));
    }

    ///////////////////
    /// Functions /////
    ///////////////////

    function registerNode(uint256 amount) public {
        if (amount < MINIMUM_STAKE) revert InsufficientStake();
        if (nodes[msg.sender].active) revert NodeAlreadyRegistered();

        bool ok = oracleToken.transferFrom(msg.sender, address(this), amount);
        if (!ok) revert TransferFailed();

        nodes[msg.sender] = OracleNode({
            stakedAmount: amount,
            lastReportedBucket: 0,
            reportCount: 0,
            claimedReportCount: 0,
            firstBucket: getCurrentBucketNumber(),
            active: true
        });
        nodeAddresses.push(msg.sender);

        emit NodeRegistered(msg.sender, amount);
    }

    function reportPrice(uint256 price) public onlyNode {
        if (price == 0) revert InvalidPrice();
        if (getEffectiveStake(msg.sender) < MINIMUM_STAKE) revert InsufficientStake();

        uint256 currentBucket = getCurrentBucketNumber();
        OracleNode storage node = nodes[msg.sender];
        if (node.lastReportedBucket == currentBucket) revert AlreadyReportedInCurrentBucket();

        BlockBucket storage bucket = blockBuckets[currentBucket];
        bucket.reporters.push(msg.sender);
        bucket.prices.push(price);

        node.lastReportedBucket = currentBucket;
        node.reportCount++;

        emit PriceReported(msg.sender, price, currentBucket);
    }

    function claimReward() public {
        OracleNode storage node = nodes[msg.sender];
        uint256 delta = node.reportCount - node.claimedReportCount;
        if (delta == 0) revert NoRewardsAvailable();

        node.claimedReportCount = node.reportCount;
        uint256 rewardAmount = delta * REWARD_PER_REPORT;
        oracleToken.mint(msg.sender, rewardAmount);

        emit NodeRewarded(msg.sender, rewardAmount);
    }

    function addStake(uint256 amount) public onlyNode {
        if (amount == 0) revert InsufficientStake();

        bool ok = oracleToken.transferFrom(msg.sender, address(this), amount);
        if (!ok) revert TransferFailed();

        nodes[msg.sender].stakedAmount += amount;
        emit StakeAdded(msg.sender, amount);
    }

    function recordBucketMedian(uint256 bucketNumber) public {
        BlockBucket storage bucket = blockBuckets[bucketNumber];
        if (bucket.medianPrice != 0) revert BucketMedianAlreadyRecorded();
        if (bucketNumber >= getCurrentBucketNumber()) revert OnlyPastBucketsAllowed();
        if (bucket.prices.length == 0) revert InvalidPrice();

        // Sao chép sang memory để không làm xáo trộn thứ tự prices/reporters trong storage
        uint256[] memory pricesCopy = bucket.prices;
        pricesCopy.sort();
        uint256 median = pricesCopy.getMedian();

        bucket.medianPrice = median;
        emit BucketMedianRecorded(bucketNumber, median);
    }

    function slashNode(
        address nodeToSlash,
        uint256 bucketNumber,
        uint256 reportIndex,
        uint256 nodeAddressesIndex
    ) public {
        if (bucketNumber >= getCurrentBucketNumber()) revert OnlyPastBucketsAllowed();

        BlockBucket storage bucket = blockBuckets[bucketNumber];
        if (bucket.medianPrice == 0) revert MedianNotRecorded();
        if (reportIndex >= bucket.reporters.length) revert IndexOutOfBounds();
        if (bucket.reporters[reportIndex] != nodeToSlash) revert NodeNotAtGivenIndex();
        if (nodeAddressesIndex >= nodeAddresses.length) revert IndexOutOfBounds();
        if (nodeAddresses[nodeAddressesIndex] != nodeToSlash) revert NodeNotAtGivenIndex();
        if (bucket.slashedOffenses[nodeToSlash]) revert NodeAlreadySlashed();

        OracleNode storage node = nodes[nodeToSlash];
        if (!node.active) revert NodeNotRegistered();

        uint256 reportedPrice = bucket.prices[reportIndex];
        if (!_checkPriceDeviated(reportedPrice, bucket.medianPrice)) revert NotDeviated();

        bucket.slashedOffenses[nodeToSlash] = true;

        uint256 actualPenalty = node.stakedAmount < MISREPORT_PENALTY
            ? node.stakedAmount
            : MISREPORT_PENALTY;
        node.stakedAmount -= actualPenalty;

        if (node.stakedAmount == 0) {
            _removeNode(nodeToSlash, nodeAddressesIndex);
        }

        uint256 slasherReward = (actualPenalty * SLASHER_REWARD_PERCENTAGE) / 100;
        if (slasherReward > 0) {
            bool ok = oracleToken.transfer(msg.sender, slasherReward);
            if (!ok) revert TransferFailed();
        }

        emit NodeSlashed(nodeToSlash, actualPenalty);
    }

    function exitNode(uint256 index) public onlyNode {
        OracleNode storage node = nodes[msg.sender];
        if (node.lastReportedBucket + WAITING_PERIOD > getCurrentBucketNumber()) {
            revert WaitingPeriodNotOver();
        }

        uint256 withdrawable = getEffectiveStake(msg.sender);
        _removeNode(msg.sender, index);
        node.stakedAmount = 0;

        if (withdrawable > 0) {
            bool ok = oracleToken.transfer(msg.sender, withdrawable);
            if (!ok) revert TransferFailed();
        }

        emit NodeExited(msg.sender, withdrawable);
    }

    ////////////////////////
    /// View Functions /////
    ////////////////////////

    function getCurrentBucketNumber() public view returns (uint256) {
        return (block.number / BUCKET_WINDOW) + 1;
    }

    function getNodeAddresses() public view returns (address[] memory) {
        return nodeAddresses;
    }

    function getLatestPrice() public view returns (uint256) {
        uint256 currentBucket = getCurrentBucketNumber();
        if (currentBucket <= 1) revert MedianNotRecorded();

        uint256 median = blockBuckets[currentBucket - 1].medianPrice;
        if (median == 0) revert MedianNotRecorded();
        return median;
    }

    function getPastPrice(uint256 bucketNumber) public view returns (uint256) {
        uint256 median = blockBuckets[bucketNumber].medianPrice;
        if (median == 0) revert MedianNotRecorded();
        return median;
    }

    function getSlashedStatus(
        address nodeAddress,
        uint256 bucketNumber
    ) public view returns (uint256 price, bool slashed) {
        BlockBucket storage bucket = blockBuckets[bucketNumber];
        uint256 len = bucket.reporters.length;
        for (uint256 i = 0; i < len; i++) {
            if (bucket.reporters[i] == nodeAddress) {
                return (bucket.prices[i], bucket.slashedOffenses[nodeAddress]);
            }
        }
        revert NodeDidNotReport();
    }

    function getEffectiveStake(address nodeAddress) public view returns (uint256) {
        OracleNode memory node = nodes[nodeAddress];
        if (!node.active) return 0;

        uint256 currentBucket = getCurrentBucketNumber();
        if (currentBucket <= node.firstBucket) return node.stakedAmount;

        uint256 expectedReports = currentBucket - node.firstBucket;
        uint256 missedReports = expectedReports > node.reportCount
            ? expectedReports - node.reportCount
            : 0;
        uint256 penalty = missedReports * INACTIVITY_PENALTY;

        if (penalty >= node.stakedAmount) return 0;
        return node.stakedAmount - penalty;
    }

    function getOutlierNodes(uint256 bucketNumber) public view returns (address[] memory) {
        BlockBucket storage bucket = blockBuckets[bucketNumber];
        if (bucket.medianPrice == 0) revert MedianNotRecorded();

        uint256 len = bucket.reporters.length;
        address[] memory tempOutliers = new address[](len);
        uint256 count = 0;

        for (uint256 i = 0; i < len; i++) {
            address reporter = bucket.reporters[i];
            if (
                !bucket.slashedOffenses[reporter] &&
                _checkPriceDeviated(bucket.prices[i], bucket.medianPrice)
            ) {
                tempOutliers[count] = reporter;
                count++;
            }
        }

        address[] memory outliers = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            outliers[i] = tempOutliers[i];
        }
        return outliers;
    }

    //////////////////////////
    /// Internal Functions ///
    //////////////////////////

    function _removeNode(address nodeAddress, uint256 index) internal {
        if (index >= nodeAddresses.length) revert IndexOutOfBounds();
        if (nodeAddresses[index] != nodeAddress) revert NodeNotAtGivenIndex();

        uint256 lastIndex = nodeAddresses.length - 1;
        if (index != lastIndex) {
            nodeAddresses[index] = nodeAddresses[lastIndex];
        }
        nodeAddresses.pop();
        nodes[nodeAddress].active = false;
    }

    function _checkPriceDeviated(uint256 reportedPrice, uint256 medianPrice) internal pure returns (bool) {
        if (medianPrice == 0) return false;
        uint256 diff = reportedPrice > medianPrice
            ? reportedPrice - medianPrice
            : medianPrice - reportedPrice;
        // Nhân chéo tránh sai số làm tròn khi chia nguyên (> đúng ngưỡng 10%)
        return diff * 10000 > medianPrice * MAX_DEVIATION_BPS;
    }
}