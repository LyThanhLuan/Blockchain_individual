pragma solidity 0.8.20; //Do not change the solidity version as it negatively impacts submission grading
// SPDX-License-Identifier: MIT

import "@openzeppelin/contracts/access/Ownable.sol";
import "./YourToken.sol";

contract Vendor is Ownable {
    /////////////////
    /// Errors //////
    /////////////////

    // Errors go here...
    error InvalidEthAmount();
    error InsufficientVendorTokenBalance(uint256 available, uint256 required);
    error EthTransferFailed(address to, uint256 amount);
    error InvalidTokenAmount();
    error InsufficientVendorEthBalance(uint256 available, uint256 required);

    //////////////////////
    /// State Variables //
    //////////////////////

    YourToken public yourToken;
    uint256 public constant tokensPerEth = 100;

    event BuyTokens(address buyer, uint256 amountOfETH, uint256 amountOfTokens);
    event SellTokens(address seller, uint256 amountOfTokens, uint256 amountOfETH);

    ////////////////
    /// Events /////
    ////////////////

    // Events go here...

    ///////////////////
    /// Constructor ///
    ///////////////////

    constructor(address tokenAddress) Ownable(msg.sender) {
        yourToken = YourToken(tokenAddress);
    }

    ///////////////////
    /// Functions /////
    ///////////////////

    function buyTokens() public payable {
        if (msg.value == 0) revert InvalidEthAmount();

        uint256 amountToBuy = msg.value * tokensPerEth;
        uint256 vendorBalance = yourToken.balanceOf(address(this));
        if (vendorBalance < amountToBuy) revert InsufficientVendorTokenBalance(vendorBalance, amountToBuy);

        bool sent = yourToken.transfer(msg.sender, amountToBuy);
        require(sent, "Failed to transfer token to user");

        emit BuyTokens(msg.sender, msg.value, amountToBuy);
    }

    function withdraw() public onlyOwner {
        uint256 ownerBalance = address(this).balance;
        require(ownerBalance > 0, "Owner has not balance to withdraw");

        (bool sent, ) = msg.sender.call{value: ownerBalance}("");
        if (!sent) revert EthTransferFailed(msg.sender, ownerBalance);
    }

    function sellTokens(uint256 _amount) public {
        if (_amount == 0) revert InvalidTokenAmount();

        uint256 userBalance = yourToken.balanceOf(msg.sender);
        require(userBalance >= _amount, "Your balance is lower than the amount of tokens you want to sell");

        uint256 amountOfETHToTransfer = _amount / tokensPerEth;
        uint256 ownerETHBalance = address(this).balance;
        if (ownerETHBalance < amountOfETHToTransfer) revert InsufficientVendorEthBalance(ownerETHBalance, amountOfETHToTransfer);

        bool sent = yourToken.transferFrom(msg.sender, address(this), _amount);
        require(sent, "Failed to transfer tokens from user to vendor");

        (bool ethSent, ) = msg.sender.call{value: amountOfETHToTransfer}("");
        if (!ethSent) revert EthTransferFailed(msg.sender, amountOfETHToTransfer);

        emit SellTokens(msg.sender, _amount, amountOfETHToTransfer);
    }
}
