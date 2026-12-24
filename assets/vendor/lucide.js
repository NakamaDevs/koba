// Makes one "lucide-NAME" class for each icon in deps/lucide/icons.
const plugin = require("tailwindcss/plugin")
const fs = require("fs")
const path = require("path")

module.exports = plugin(function({matchComponents, theme}) {
  const directory = path.join(__dirname, "../../deps/lucide/icons")
  const values = {}
  fs.readdirSync(directory).filter(file => file.endsWith(".svg")).forEach(file => {
    values[path.basename(file, ".svg")] = path.join(directory, file)
  })
  matchComponents({
    lucide: file => {
      const svg = encodeURIComponent(fs.readFileSync(file, "utf8").replace(/\r?\n/g, " "))
      const mask = `url('data:image/svg+xml;utf8,${svg}')`
      return {
        "-webkit-mask": `${mask} center / contain no-repeat`,
        "mask": `${mask} center / contain no-repeat`,
        "background-color": "currentColor",
        "display": "inline-block",
        "flex-shrink": "0",
        "width": theme("spacing.4"),
        "height": theme("spacing.4")
      }
    }
  }, {values})
})
