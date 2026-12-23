// SPDX-License-Identifier: MIT
pragma solidity 0.8.20; //Do not change the solidity version as it negatively impacts submission grading

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract DEX {
    /////////////////
    /// Errors //////
    /////////////////

    // Errors go here
    error TokenTransferFailed(); // Should already exist
    error InvalidEthAmount();
    error InvalidTokenAmount();
    error InsufficientTokenBalance(uint256 available, uint256 required);
    error InsufficientTokenAllowance(uint256 available, uint256 required);
    error EthTransferFailed(address to, uint256 amount);
    error DexAlreadyInitialized();
    error InsufficientLiquidity();

    //////////////////////
    /// State Variables //
    //////////////////////

    IERC20 public immutable token;
    uint256 public totalLiquidity;
    mapping(address => uint256) public liquidity;   

    ////////////////
    /// Events /////
    ////////////////

    // Events go here...
    event EthToTokenSwap(address swapper, uint256 tokenOutput, uint256 ethInput);
    event TokenToEthSwap(address swapper, uint256 tokensInput, uint256 ethOutput);
    event LiquidityProvided(
    address liquidityProvider,
    uint256 liquidityMinted,
    uint256 ethInput,
    uint256 tokensInput
    );

    event LiquidityRemoved(
        address liquidityRemover,
        uint256 liquidityWithdrawn,
        uint256 tokensOutput,
        uint256 ethOutput
    );

    ///////////////////
    /// Constructor ///
    ///////////////////

    constructor(address tokenAddr) {
        token = IERC20(tokenAddr);
    }

    ///////////////////
    /// Functions /////
    ///////////////////

    // Khởi tạo bể thanh khoản lần đầu
    function init(uint256 tokens) public payable returns (uint256) {
        if (totalLiquidity != 0) {
            revert DexAlreadyInitialized();
        }
        totalLiquidity = address(this).balance;
        liquidity[msg.sender] = totalLiquidity;
        require(
            token.transferFrom(msg.sender, address(this), tokens),
            "DEX: init - transfer did not transact"
        );
        return totalLiquidity;
    }

    // Công thức AMM tích số không đổi có phí 0.3% (997/1000)
    function price(
        uint256 xInput,
        uint256 xReserves,
        uint256 yReserves
    ) public pure returns (uint256 yOutput) {
        uint256 xInputWithFee = xInput * 997;
        uint256 numerator = xInputWithFee * yReserves;
        uint256 denominator = (xReserves * 1000) + xInputWithFee;
        return numerator / denominator;
    }

    // Trả về cổ phần thanh khoản của một địa chỉ
    function getLiquidity(address lp) public view returns (uint256) {
        return liquidity[lp];
    }

    function ethToToken() public payable returns (uint256 tokenOutput) {
        if (msg.value == 0) {
            revert InvalidEthAmount();
        }
        uint256 ethReserve = address(this).balance - msg.value;
        uint256 tokenReserve = token.balanceOf(address(this));
        tokenOutput = price(msg.value, ethReserve, tokenReserve);

        if (!token.transfer(msg.sender, tokenOutput)) {
            revert TokenTransferFailed();
        }
        emit EthToTokenSwap(msg.sender, tokenOutput, msg.value);
        return tokenOutput;
    }

    function tokenToEth(uint256 tokenInput) public returns (uint256 ethOutput) {
        if (tokenInput == 0) {
            revert InvalidTokenAmount();
        }
        uint256 userBalance = token.balanceOf(msg.sender);
        if (userBalance < tokenInput) {
            revert InsufficientTokenBalance(userBalance, tokenInput);
        }
        uint256 userAllowance = token.allowance(msg.sender, address(this));
        if (userAllowance < tokenInput) {
            revert InsufficientTokenAllowance(userAllowance, tokenInput);
        }

        // Đọc tokenReserve trước khi kéo token vào contract
        uint256 tokenReserve = token.balanceOf(address(this));
        ethOutput = price(tokenInput, tokenReserve, address(this).balance);

        if (!token.transferFrom(msg.sender, address(this), tokenInput)) {
            revert TokenTransferFailed();
        }
        (bool sent, ) = msg.sender.call{value: ethOutput}("");
        if (!sent) {
            revert EthTransferFailed(msg.sender, ethOutput);
        }
        emit TokenToEthSwap(msg.sender, tokenInput, ethOutput);
        return ethOutput;
    }

    // Nạp thêm thanh khoản theo đúng tỷ lệ hiện tại của bể (nhớ approve trước khi gọi)
    function deposit() public payable returns (uint256 tokensDeposited) {
        if (msg.value == 0) {
            revert InvalidEthAmount();
        }
        uint256 ethReserve = address(this).balance - msg.value;
        uint256 tokenReserve = token.balanceOf(address(this));
        uint256 tokenDeposit = ((msg.value * tokenReserve) / ethReserve) + 1;

        require(token.balanceOf(msg.sender) >= tokenDeposit, "insufficient token balance");
        require(token.allowance(msg.sender, address(this)) >= tokenDeposit, "insufficient allowance");

        uint256 liquidityMinted = (msg.value * totalLiquidity) / ethReserve;
        liquidity[msg.sender] += liquidityMinted;
        totalLiquidity += liquidityMinted;

        require(
            token.transferFrom(msg.sender, address(this), tokenDeposit),
            "deposit(): reverted transfer"
        );
        emit LiquidityProvided(msg.sender, liquidityMinted, msg.value, tokenDeposit);
        return tokenDeposit;
    }

    // Rút thanh khoản (cập nhật state trước khi chuyển tiền ra)
    function withdraw(uint256 amount) public returns (uint256 ethAmount, uint256 tokenAmount) {
        if (liquidity[msg.sender] < amount) {
            revert InsufficientLiquidity();
        }
        uint256 ethReserve = address(this).balance;
        uint256 tokenReserve = token.balanceOf(address(this));

        uint256 ethWithdrawn = (amount * ethReserve) / totalLiquidity;
        tokenAmount = (amount * tokenReserve) / totalLiquidity;

        liquidity[msg.sender] -= amount;
        totalLiquidity -= amount;

        (bool sent, ) = payable(msg.sender).call{value: ethWithdrawn}("");
        require(sent, "withdraw(): revert in transferring eth to you!");
        require(
            token.transfer(msg.sender, tokenAmount),
            "withdraw(): revert in transferring tokens to you!"
        );
        emit LiquidityRemoved(msg.sender, amount, tokenAmount, ethWithdrawn);
        return (ethWithdrawn, tokenAmount);
    }
}
