import { createPublicClient, http, getAddress, type Address } from "viem";

const PROXY: Address = "0xC8A8DF9B210243c55D31c73090F06787aD0A1Bf6";
const RPC = process.env.PLASMA_RPC ?? "https://rpc.plasma.to";

const SLOT_IMPL =
  "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc"; // EIP-1967 implementation
const SLOT_ADMIN =
  "0xb53127684a568b3173ae13b9f8a6016e243e63b6e8ee1178d6a717850b5d6103"; // EIP-1967 admin (Transparent)
const SLOT_BEACON =
  "0xa3f0ad74e5423aebfd80d3ef4346578335a9a72aeaee59ff6cb3582b35133d50"; // EIP-1967 beacon

const slotToAddress = (hex: string): Address =>
  getAddress("0x" + hex.slice(-40));

async function main() {
  const client = createPublicClient({ transport: http(RPC) });

  const chainId = await client.getChainId();

  const [implRaw, adminRaw, beaconRaw, code] = await Promise.all([
    client.getStorageAt({ address: PROXY, slot: SLOT_IMPL }),
    client.getStorageAt({ address: PROXY, slot: SLOT_ADMIN }),
    client.getStorageAt({ address: PROXY, slot: SLOT_BEACON }),
    client.getCode({ address: PROXY }),
  ]);

  const impl = implRaw ? slotToAddress(implRaw) : null;
  const admin = adminRaw ? slotToAddress(adminRaw) : null;
  const beacon = beaconRaw ? slotToAddress(beaconRaw) : null;

  console.log("Chain ID:           ", chainId);
  console.log("Proxy:              ", PROXY);
  console.log("Implementation:     ", impl);
  console.log("Admin (Transparent):", admin);
  console.log("Beacon:             ", beacon);
  console.log(
    "Bytecode size:      ",
    code ? (code.length - 2) / 2 : 0,
    "bytes",
  );

  // Try to read owner() of the proxy (works for UUPS where owner == upgrader)
  try {
    const ownerData = await client.call({
      to: PROXY,
      data: "0x8da5cb5b", // owner()
    });
    if (ownerData.data && ownerData.data !== "0x") {
      console.log("Proxy owner():      ", slotToAddress(ownerData.data));
    }
  } catch {
    /* not all proxies expose owner() at this level */
  }

  // If admin is a contract, try to read its owner() (ProxyAdmin pattern)
  if (admin && admin !== "0x0000000000000000000000000000000000000000") {
    const adminCode = await client.getCode({ address: admin });
    const isContract = adminCode && adminCode !== "0x";
    console.log("Admin is contract:  ", !!isContract);

    if (isContract) {
      try {
        const adminOwner = await client.call({
          to: admin,
          data: "0x8da5cb5b", // owner()
        });
        if (adminOwner.data && adminOwner.data !== "0x") {
          console.log("ProxyAdmin.owner(): ", slotToAddress(adminOwner.data));
        }
      } catch {
        /* not a ProxyAdmin */
      }
    }
  }

  console.log("\n--- Proxy type guess ---");
  if (admin && admin !== "0x0000000000000000000000000000000000000000") {
    console.log("Likely TransparentUpgradeableProxy.");
    console.log(
      "→ Upgrade via: ProxyAdmin.upgradeAndCall(proxy, newImpl, data) called by ProxyAdmin.owner()",
    );
  } else if (
    beacon &&
    beacon !== "0x0000000000000000000000000000000000000000"
  ) {
    console.log("BeaconProxy. Upgrade via the beacon contract.");
  } else {
    console.log(
      "Likely UUPS. Upgrade via: proxy.upgradeToAndCall(newImpl, data) called by proxy owner().",
    );
  }

  console.log("\n--- Tenderly simulation inputs ---");
  console.log("Network: Plasma (chainId", chainId + ")");
  console.log("From:    <upgrader address printed above>");
  console.log(
    "To:      ",
    admin && admin !== "0x0000000000000000000000000000000000000000"
      ? admin
      : PROXY,
  );
  console.log(
    "Function: upgradeToAndCall(address,bytes) or upgradeAndCall(address,address,bytes)",
  );
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
