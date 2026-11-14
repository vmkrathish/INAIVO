import fs from "node:fs";
const t = JSON.parse(fs.readFileSync("packages/ui-tokens/tokens.json","utf8"));
const vars = [];
for (const fam of ["color","spacing","radius","shadow"]) {
  for (const k of t[fam].tokens) {
    const v = typeof k.value === "string" ? k.value : k.value.light;
    vars.push(`--${k.name}: ${v};`);
  }
}
vars.push(`--font-sans: ${t.type.families.sans};`);
fs.writeFileSync("packages/ui-tokens/src/tokens.css", `:root {\n  ${vars.join("\n  ")}\n}\n`);
console.log("Wrote packages/ui-tokens/src/tokens.css");
