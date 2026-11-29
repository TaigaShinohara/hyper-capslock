// Run with Node 20+. Use the same upstream simulator version as the Windows guide.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";

const upstream = "https://raw.githubusercontent.com/jtroo/jtroo.github.io/87de4d9bef978110968686d16291cf289c3cd25b/";
async function asset(name) {
    const response = await fetch(new URL(name, upstream));
    if (!response.ok) throw new Error(name + " HTTP " + response.status);
    return Buffer.from(await response.arrayBuffer());
}
const [moduleBytes, wasm, config] = await Promise.all([
    asset("kanata_wasm.js"),
    asset("kanata_wasm_bg.wasm"),
    readFile(new URL("../windows/kanata/hyper-capslock.kbd", import.meta.url), "utf8"),
]);
const simulator = await import("data:text/javascript;base64," + moduleBytes.toString("base64"));
simulator.initSync({ module: wasm });

function output(sequence) {
    const trace = simulator.simulate(config, sequence);
    assert.doesNotMatch(trace, /error/i);
    return trace.split("\n").filter(line => line.startsWith("out:")).map(line => line.replace(/\s+/g, " ").trim());
}

for (const [key, label] of [["ret", "Enter"], ["kprt", "KpEnter"]]) {
    test("Hyper suppresses " + key + " while ordinary Enter works", () => {
        assert.deepEqual(output("d:" + key + " t:30 u:" + key + " t:20"), ["out:↓(press) " + label, "out:↑(release) " + label]);
        for (const delay of [20, 300]) {
            assert.deepEqual(output("d:caps t:" + delay + " d:" + key + " t:20 u:" + key + " t:20 u:caps t:20"), []);
            assert.deepEqual(output("d:caps t:" + delay + " d:" + key + " t:20 u:caps t:20 r:" + key + " t:20 u:" + key + " t:20"), []);
        }
    });
}

for (const key of ["c", "t"]) {
    test("Hyper suppresses " + key + " regardless of foreground, while plain typing works", () => {
        const label = key.toUpperCase();
        assert.deepEqual(output(`d:${key} t:20 u:${key} t:20`), [`out:↓(press) ${label}`, `out:↑(release) ${label}`]);
        for (const delay of [20, 300]) {
            assert.deepEqual(output(`d:caps t:${delay} d:${key} t:20 u:${key} t:20 u:caps t:20`), []);
            assert.deepEqual(output(`d:caps t:${delay} d:${key} t:20 u:caps t:20 r:${key} t:20 u:${key} t:20`), []);
        }
    });
}

test("a tap followed immediately by holding Caps+2 sends Escape then Win+2", () => {
    assert.deepEqual(output("d:caps t:30 u:caps t:50 d:caps t:300 d:2 t:40 u:2 t:30 u:caps t:20"), [
        "out:↓(press) Escape", "out:↑(release) Escape", "out:↓(press) LGui", "out:↓(press) Kb2",
        "out:↑(release) LGui", "out:↑(release) Kb2",
    ]);
});
