const fs = require("fs");
const path = require("path");

async function readJsonOrText(res) {
  const text = await res.text();
  try { return JSON.parse(text); } catch { return { raw: text.slice(0, 300), httpStatus: res.status }; }
}

async function main() {
  const envText = fs.readFileSync(path.join("packages", "hardhat", ".env"), "utf8");
  const match = envText.match(/^\s*ETHERSCAN_API_KEY\s*=\s*(.+)\s*$/m);
  if (!match) throw new Error("Khong tim thay ETHERSCAN_API_KEY trong packages/hardhat/.env");
  const apikey = match[1].trim().replace(/^["']|["']$/g, "");
  console.log("Key length:", apikey.length);

  const address = "0xe35e9f7a54f9aa8200697d2d403547c5b097034b";
  const baseUrl = "https://api.etherscan.io/v2/api?chainid=11155111";

  const statusRes = await fetch(
    `${baseUrl}&module=contract&action=getsourcecode&address=${address}&apikey=${apikey}`,
    { signal: AbortSignal.timeout(15000) }
  );
  const statusJson = await readJsonOrText(statusRes);
  console.log("getsourcecode:", statusJson.status, statusJson.message, Array.isArray(statusJson.result) ? "" : statusJson.result || statusJson.raw);
  if (Array.isArray(statusJson.result) && statusJson.result[0] && statusJson.result[0].ABI !== "Contract source code not verified") {
    console.log("Vendor DA DUOC VERIFY!");
    return;
  }
  if (statusJson.status !== "1") return;

  const dir = path.join("packages", "hardhat", "artifacts", "build-info");
  const files = fs
    .readdirSync(dir)
    .filter(f => f.endsWith(".json") && !f.includes(".output."))
    .map(f => ({
      f,
      t: fs.statSync(path.join(dir, f)).mtimeMs,
      d: JSON.parse(fs.readFileSync(path.join(dir, f), "utf8")),
    }))
    .filter(o => Object.keys((o.d.input || o.d).sources || {}).some(k => k.endsWith("Vendor.sol")))
    .sort((a, b) => b.t - a.t);

  if (!files.length) throw new Error("Khong tim thay build-info chua Vendor.sol");
  const input = files[0].d.input || files[0].d;
  const contractKey = Object.keys(input.sources).find(k => k.endsWith("Vendor.sol"));
  console.log("build-info:", files[0].f, "| total:", files.length, "| contract:", contractKey);

  const body = new URLSearchParams({
    apikey,
    module: "contract",
    action: "verifysourcecode",
    contractaddress: address,
    sourceCode: JSON.stringify(input),
    codeformat: "solidity-standard-json-input",
    contractname: `${contractKey}:Vendor`,
    compilerversion: "v0.8.20+commit.a1b79de6",
    constructorArguements: "00000000000000000000000095e2af76f02277a99c51fe9e1ee72fe3556de6b4",
    licenseType: "3",
  });

  const submitRes = await fetch(baseUrl, {
    method: "POST",
    body,
    signal: AbortSignal.timeout(20000),
  });
  const submitJson = await readJsonOrText(submitRes);
  console.log("Submit:", submitJson);
  if (submitJson.status !== "1") return;

  const guid = submitJson.result;
  for (let i = 1; i <= 6; i++) {
    await new Promise(r => setTimeout(r, 5000));
    const checkRes = await fetch(
      `${baseUrl}&module=contract&action=checkverifystatus&guid=${encodeURIComponent(guid)}&apikey=${apikey}`,
      { signal: AbortSignal.timeout(15000) }
    );
    const checkJson = await readJsonOrText(checkRes);
    console.log(`Check #${i}:`, checkJson);
    if (checkJson.result !== "Pending in queue") break;
  }
}

main().catch(err => console.error("LOI:", err));