// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {CCIPLocalSimulatorFork} from "@chainlink-local/src/ccip/CCIPLocalSimulatorFork.sol";
import {Register} from "@chainlink-local/src/ccip/Register.sol";
import {RegistryModuleOwnerCustom} from "@ccip/contracts/src/v0.8/ccip/tokenAdminRegistry/RegistryModuleOwnerCustom.sol";
import {TokenAdminRegistry} from "@ccip/contracts/src/v0.8/ccip/tokenAdminRegistry/TokenAdminRegistry.sol";
import {TokenPool} from "@ccip/contracts/src/v0.8/ccip/pools/TokenPool.sol";
import {RateLimiter} from "@ccip/contracts/src/v0.8/ccip/libraries/RateLimiter.sol";
import {Client} from "@ccip/contracts/src/v0.8/ccip/libraries/Client.sol";
import {IRouterClient} from "@ccip/contracts/src/v0.8/ccip/interfaces/IRouterClient.sol";
import {IERC20} from "@ccip/contracts/src/v0.8/vendor/openzeppelin-solidity/v4.8.3/contracts/token/ERC20/IERC20.sol";

import {RebaseToken} from "../src/RebaseToken.sol";
import {RebaseTokenPool} from "../src/RebaseTokenPool.sol";
import {Vault} from "../src/Vault.sol";
import {IRebaseToken} from "../src/interfaces/IRebaseToken.sol";

contract CrossChain is Test {
    address private OWNER = makeAddr("owner");
    address private USER = makeAddr("user");
    uint256 private constant SEND_VALUE = 1e5;

    uint256 sepoliaFork;
    uint256 arbSepoliaFork;

    CCIPLocalSimulatorFork ccipLocalSimulatorFork;

    RebaseToken sepoliaToken;
    RebaseToken arbSepoliaToken;

    Vault sepoliaVault;

    RebaseTokenPool sepoliaPool;
    RebaseTokenPool arbSepoliaPool;

    Register.NetworkDetails sepoliaNetworkDetails;
    Register.NetworkDetails arbSepoliaNetworkDetails;

    function setUp() public {
        sepoliaFork = vm.createSelectFork("sepolia-eth");
        arbSepoliaFork = vm.createFork("arb-sepolia");

        ccipLocalSimulatorFork = new CCIPLocalSimulatorFork();
        vm.makePersistent(address(ccipLocalSimulatorFork));
        // 1. Deploy and configure on SEPOLIA
        sepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(
            block.chainid
        );
        vm.startPrank(OWNER);
        sepoliaToken = new RebaseToken();
        sepoliaVault = new Vault(IRebaseToken(address(sepoliaToken)));
        sepoliaPool = new RebaseTokenPool(
            IERC20(address(sepoliaToken)),
            new address[](0),
            sepoliaNetworkDetails.rmnProxyAddress,
            sepoliaNetworkDetails.routerAddress
        );
        sepoliaToken.grantMintAndBurnRole(address(sepoliaVault));
        sepoliaToken.grantMintAndBurnRole(address(sepoliaPool));
        RegistryModuleOwnerCustom(
            address(sepoliaNetworkDetails.registryModuleOwnerCustomAddress)
        ).registerAdminViaOwner(address(sepoliaToken));
        TokenAdminRegistry(
            address(sepoliaNetworkDetails.tokenAdminRegistryAddress)
        ).acceptAdminRole(address(sepoliaToken));
        TokenAdminRegistry(
            address(sepoliaNetworkDetails.tokenAdminRegistryAddress)
        ).setPool(address(sepoliaToken), address(sepoliaPool));
        vm.stopPrank();

        // 2. Deploy and configure on ARB SEPOLIA;
        vm.selectFork(arbSepoliaFork);
        arbSepoliaNetworkDetails = ccipLocalSimulatorFork.getNetworkDetails(
            block.chainid
        );
        vm.startPrank(OWNER);
        arbSepoliaToken = new RebaseToken();
        arbSepoliaPool = new RebaseTokenPool(
            IERC20(address(arbSepoliaToken)),
            new address[](0),
            arbSepoliaNetworkDetails.rmnProxyAddress,
            arbSepoliaNetworkDetails.routerAddress
        );

        arbSepoliaToken.grantMintAndBurnRole(address(arbSepoliaPool));
        RegistryModuleOwnerCustom(
            address(arbSepoliaNetworkDetails.registryModuleOwnerCustomAddress)
        ).registerAdminViaOwner(address(arbSepoliaToken));
        TokenAdminRegistry(
            address(arbSepoliaNetworkDetails.tokenAdminRegistryAddress)
        ).acceptAdminRole(address(arbSepoliaToken));
        TokenAdminRegistry(
            address(arbSepoliaNetworkDetails.tokenAdminRegistryAddress)
        ).setPool(address(arbSepoliaToken), address(arbSepoliaPool));
        vm.stopPrank();
    }

    function configureTokenPool(
        uint256 fork,
        address localPoolAddress,
        address remotePoolAddress,
        address remoteTokenAddress,
        uint64 remoteChainSelector
    ) public {
        vm.selectFork(fork);
        vm.prank(OWNER);
        // bytes[] memory remotePoolAddresses = new bytes[](1);
        // remotePoolAddresses[0] = abi.encode(remotePoolAddress);
        TokenPool.ChainUpdate[]
            memory chainsToAdd = new TokenPool.ChainUpdate[](1);
        bytes[] memory remotePoolAddresses = new bytes[](1);
        remotePoolAddresses[0] = abi.encode(remotePoolAddress);

        chainsToAdd[0] = TokenPool.ChainUpdate({
            remoteChainSelector: remoteChainSelector,
            remotePoolAddresses: remotePoolAddresses,
            remoteTokenAddress: abi.encode(remoteTokenAddress),
            outboundRateLimiterConfig: RateLimiter.Config({
                isEnabled: false,
                capacity: 0,
                rate: 0
            }),
            inboundRateLimiterConfig: RateLimiter.Config({
                isEnabled: false,
                capacity: 0,
                rate: 0
            })
        });

        uint64[] memory remoteChainSelectorsToRemove = new uint64[](0);
        TokenPool(localPoolAddress).applyChainUpdates(
            remoteChainSelectorsToRemove,
            chainsToAdd
        );
    }

    function bridgeTokens(
        uint256 amountToBridge,
        uint256 localFork,
        uint256 remoteFork,
        Register.NetworkDetails memory localNetworkDetails,
        Register.NetworkDetails memory remoteNetworkDetails,
        RebaseToken localToken,
        RebaseToken remoteToken
    ) public {
        vm.selectFork(localFork);
        Client.EVMTokenAmount[]
            memory tokenAmounts = new Client.EVMTokenAmount[](1);
        tokenAmounts[0] = Client.EVMTokenAmount({
            token: address(localToken),
            amount: amountToBridge
        });
        Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
            receiver: abi.encode(USER),
            data: "",
            tokenAmounts: tokenAmounts,
            feeToken: localNetworkDetails.linkAddress,
            extraArgs: ""
            // extraArgs: Client._argsToBytes(
            //     Client.EVMExtraArgsV2({
            //         gasLimit: 100_0000,
            //         allowOutOfOrderExecution: false
            //     })
            // )
        });

        uint256 fee = IRouterClient(localNetworkDetails.routerAddress).getFee(
            remoteNetworkDetails.chainSelector,
            message
        );

        ccipLocalSimulatorFork.requestLinkFromFaucet(USER, fee);
        vm.startPrank(USER);
        IERC20(localNetworkDetails.linkAddress).approve(
            localNetworkDetails.routerAddress,
            fee
        );
        IERC20(address(localToken)).approve(
            localNetworkDetails.routerAddress,
            amountToBridge
        );

        uint256 localBalanceBefore = localToken.balanceOf(USER);
        IRouterClient(localNetworkDetails.routerAddress).ccipSend(
            remoteNetworkDetails.chainSelector,
            message
        );
        vm.stopPrank();
        uint256 localBalanceAfter = localToken.balanceOf(USER);
        uint256 userLocalInterestRate = localToken.getUserInterestRate(USER);

        assertEq(localBalanceBefore - amountToBridge, localBalanceAfter);

        // console.log("Remote Network ", remoteNetworkDetails.chainSelector);
        // console.log("Local Network ", localNetworkDetails.chainSelector);

        vm.selectFork(remoteFork);
        vm.warp(block.timestamp + 900);
        uint256 remoteBalanceBeforeBridge = IERC20(address(remoteToken))
            .balanceOf(USER);

        vm.selectFork(localFork);
        ccipLocalSimulatorFork.switchChainAndRouteMessage(remoteFork);
        uint256 remoteBalanceAfterBridge = IERC20(address(remoteToken))
            .balanceOf(USER);
        uint256 userRemoteInterestRate = remoteToken.getUserInterestRate(USER);

        // console.log("Amount to Bridge ", amountToBridge);
        // console.log("Remote balance after ", remoteBalanceAfterBridge);
        // assertEq(
        //     remoteBalanceBeforeBridge + amountToBridge,
        //     remoteBalanceAfterBridge
        // );
        // assertEq(userLocalInterestRate, userRemoteInterestRate);
    }

    // function bridgeTokens(
    //     uint256 amountToBridge,
    //     uint256 localFork,
    //     uint256 remoteFork,
    //     Register.NetworkDetails memory localNetworkDetails,
    //     Register.NetworkDetails memory remoteNetworkDetails,
    //     RebaseToken localToken,
    //     RebaseToken remoteToken
    // ) public {
    //     // Create the message to send tokens cross-chain
    //     vm.selectFork(localFork);
    //     vm.startPrank(USER);
    //     Client.EVMTokenAmount[]
    //         memory tokenToSendDetails = new Client.EVMTokenAmount[](1);
    //     Client.EVMTokenAmount memory tokenAmount = Client.EVMTokenAmount({
    //         token: address(localToken),
    //         amount: amountToBridge
    //     });
    //     tokenToSendDetails[0] = tokenAmount;
    //     // Approve the router to burn tokens on users behalf
    //     IERC20(address(localToken)).approve(
    //         localNetworkDetails.routerAddress,
    //         amountToBridge
    //     );

    //     Client.EVM2AnyMessage memory message = Client.EVM2AnyMessage({
    //         receiver: abi.encode(USER), // we need to encode the address to bytes
    //         data: "", // We don't need any data for this example
    //         tokenAmounts: tokenToSendDetails, // this needs to be of type EVMTokenAmount[] as you could send multiple tokens
    //         extraArgs: "", // We don't need any extra args for this example
    //         feeToken: localNetworkDetails.linkAddress // The token used to pay for the fee
    //     });
    //     // Get and approve the fees
    //     vm.stopPrank();
    //     // Give the user the fee amount of LINK
    //     ccipLocalSimulatorFork.requestLinkFromFaucet(
    //         USER,
    //         IRouterClient(localNetworkDetails.routerAddress).getFee(
    //             remoteNetworkDetails.chainSelector,
    //             message
    //         )
    //     );
    //     vm.startPrank(USER);
    //     IERC20(localNetworkDetails.linkAddress).approve(
    //         localNetworkDetails.routerAddress,
    //         IRouterClient(localNetworkDetails.routerAddress).getFee(
    //             remoteNetworkDetails.chainSelector,
    //             message
    //         )
    //     ); // Approve the fee
    //     // log the values before bridging
    //     uint256 balanceBeforeBridge = IERC20(address(localToken)).balanceOf(
    //         USER
    //     );
    //     console.log("Local balance before bridge: %d", balanceBeforeBridge);

    //     IRouterClient(localNetworkDetails.routerAddress).ccipSend(
    //         remoteNetworkDetails.chainSelector,
    //         message
    //     ); // Send the message
    //     uint256 sourceBalanceAfterBridge = IERC20(address(localToken))
    //         .balanceOf(USER);
    //     console.log("Local balance after bridge: %d", sourceBalanceAfterBridge);
    //     assertEq(
    //         sourceBalanceAfterBridge,
    //         balanceBeforeBridge - amountToBridge
    //     );
    //     vm.stopPrank();

    //     vm.selectFork(remoteFork);
    //     // Pretend it takes 15 minutes to bridge the tokens
    //     vm.warp(block.timestamp + 900);
    //     // get initial balance on Arbitrum
    //     uint256 initialArbBalance = IERC20(address(remoteToken)).balanceOf(
    //         USER
    //     );
    //     console.log("Remote balance before bridge: %d", initialArbBalance);
    //     vm.selectFork(localFork); // in the latest version of chainlink-local, it assumes you are currently on the local fork before calling switchChainAndRouteMessage
    //     ccipLocalSimulatorFork.switchChainAndRouteMessage(remoteFork);

    //     console.log(
    //         "Remote user interest rate: %d",
    //         remoteToken.getUserInterestRate(USER)
    //     );
    //     uint256 destBalance = IERC20(address(remoteToken)).balanceOf(USER);
    //     console.log("Remote balance after bridge: %d", destBalance);
    //     assertEq(destBalance, initialArbBalance + amountToBridge);
    // }

    function testBridgeAllTokens() public {
        configureTokenPool(
            sepoliaFork,
            address(sepoliaPool),
            address(arbSepoliaPool),
            address(arbSepoliaToken),
            arbSepoliaNetworkDetails.chainSelector
        );
        configureTokenPool(
            arbSepoliaFork,
            address(arbSepoliaPool),
            address(sepoliaPool),
            address(sepoliaToken),
            sepoliaNetworkDetails.chainSelector
        );
        vm.selectFork(sepoliaFork);
        vm.deal(USER, SEND_VALUE);
        vm.prank(USER);
        sepoliaVault.deposit{value: SEND_VALUE}();
        assert(sepoliaToken.balanceOf(USER) == SEND_VALUE);

        bridgeTokens(
            SEND_VALUE,
            sepoliaFork,
            arbSepoliaFork,
            sepoliaNetworkDetails,
            arbSepoliaNetworkDetails,
            sepoliaToken,
            arbSepoliaToken
        );

        vm.selectFork(arbSepoliaFork);
        vm.warp(block.timestamp + 900);
        bridgeTokens(
            arbSepoliaToken.balanceOf(USER),
            arbSepoliaFork,
            sepoliaFork,
            arbSepoliaNetworkDetails,
            sepoliaNetworkDetails,
            arbSepoliaToken,
            sepoliaToken
        );
    }

    // function testBridgeAllTokens() public {
    //     configureTokenPool(
    //         sepoliaFork,
    //         address(sepoliaPool),
    //         address(arbSepoliaPool),
    //         address(arbSepoliaToken)
    //     );
    //     configureTokenPool(
    //         arbSepoliaFork,
    //         address(arbSepoliaPool),
    //         address(sepoliaPool),
    //         address(sepoliaToken)
    //     );
    //     // We are working on the source chain (Sepolia)
    //     vm.selectFork(sepoliaFork);
    //     // Pretend a user is interacting with the protocol
    //     // Give the user some ETH
    //     vm.deal(USER, SEND_VALUE);
    //     vm.startPrank(USER);
    //     // Deposit to the vault and receive tokens
    //     Vault(payable(address(sepoliaVault))).deposit{value: SEND_VALUE}();
    //     // bridge the tokens
    //     console.log("Bridging %d tokens", SEND_VALUE);
    //     uint256 startBalance = IERC20(address(sepoliaToken)).balanceOf(USER);
    //     assertEq(startBalance, SEND_VALUE);
    //     vm.stopPrank();
    //     // bridge ALL TOKENS to the destination chain
    //     bridgeTokens(
    //         SEND_VALUE,
    //         sepoliaFork,
    //         arbSepoliaFork,
    //         sepoliaNetworkDetails,
    //         arbSepoliaNetworkDetails,
    //         sepoliaToken,
    //         arbSepoliaToken
    //     );
    // }
}
