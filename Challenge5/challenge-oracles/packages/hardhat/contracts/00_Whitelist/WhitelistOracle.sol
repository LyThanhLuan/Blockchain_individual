//SPDX-License-Identifier: MIT
pragma solidity >=0.8.0 <0.9.0;

import "./SimpleOracle.sol";
import { StatisticsUtils } from "../utils/StatisticsUtils.sol";

contract WhitelistOracle {
    using StatisticsUtils for uint256[];

    /////////////////
    /// Errors //////
    /////////////////

    error OnlyOwner();
    error IndexOutOfBounds();
    error NoOraclesAvailable();

    //////////////////////
    /// State Variables //
    //////////////////////

    address public owner;
    SimpleOracle[] public oracles;
    uint256 public constant STALE_DATA_WINDOW = 24 seconds;

    ////////////////
    /// Events /////
    ////////////////

    event OracleAdded(address oracleAddress, address oracleOwner);
    event OracleRemoved(address oracleAddress);

    ///////////////////
    /// Modifiers /////
    ///////////////////

    /**
     * @notice Modifier to restrict function access to the contract owner
     * @dev Currently disabled to make it easy for you to impersonate the owner
     */
    modifier onlyOwner() {
        // if (msg.sender != owner) revert OnlyOwner();
        _;
    }

    ///////////////////
    /// Constructor ///
    ///////////////////

    constructor() {
        owner = msg.sender;
    }

    ///////////////////
    /// Functions /////
    ///////////////////

    function addOracle(address _owner) public onlyOwner {
        SimpleOracle newOracle = new SimpleOracle(_owner);
        oracles.push(newOracle);
        emit OracleAdded(address(newOracle), _owner);
    }

    function removeOracle(uint256 index) public onlyOwner {
        if (index >= oracles.length) revert IndexOutOfBounds();

        address oracleAddress = address(oracles[index]);
        uint256 lastIndex = oracles.length - 1;
        if (index != lastIndex) {
            oracles[index] = oracles[lastIndex];
        }
        oracles.pop();

        emit OracleRemoved(oracleAddress);
    }

    function getPrice() public view returns (uint256) {
        if (oracles.length == 0) revert NoOraclesAvailable();

        uint256[] memory tempPrices = new uint256[](oracles.length);
        uint256 count = 0;

        for (uint256 i = 0; i < oracles.length; i++) {
            (uint256 price, uint256 timestamp) = oracles[i].getPrice();
            if (timestamp > 0 && block.timestamp - timestamp <= STALE_DATA_WINDOW) {
                tempPrices[count] = price;
                count++;
            }
        }

        if (count == 0) revert NoOraclesAvailable();

        uint256[] memory validPrices = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            validPrices[i] = tempPrices[i];
        }

        validPrices.sort();
        return validPrices.getMedian();
    }

    function getActiveOracleNodes() public view returns (address[] memory) {
        address[] memory tempActive = new address[](oracles.length);
        uint256 count = 0;

        for (uint256 i = 0; i < oracles.length; i++) {
            (, uint256 timestamp) = oracles[i].getPrice();
            if (timestamp > 0 && block.timestamp - timestamp <= STALE_DATA_WINDOW) {
                tempActive[count] = address(oracles[i]);
                count++;
            }
        }

        address[] memory activeNodes = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            activeNodes[i] = tempActive[i];
        }

        return activeNodes;
    }
}