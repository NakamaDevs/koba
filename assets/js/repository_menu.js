// Right-click on a repository name: its tickets in Koba, or GitHub.
// The menu is a manual popover. An automatic one closes when the button goes up.
export const RepositoryMenu = {
  mounted() {
    this.close = e => {
      const menu = document.getElementById("repository-menu")
      if (!menu?.matches(":popover-open")) return
      if (e.type === "pointerdown" && menu.contains(e.target)) return
      if (e.type === "keydown" && e.key !== "Escape") return
      menu.hidePopover()
    }
    this.el.addEventListener("contextmenu", e => {
      const name = e.target.closest("[data-koba]")
      if (!name) return
      e.preventDefault()
      const menu = document.getElementById("repository-menu")
      for (const target of ["koba", "github"]) {
        const item = document.getElementById(`repository-menu-${target}`)
        const address = name.dataset[target]
        item.hidden = !address
        if (address) item.href = address
      }
      menu.showPopover()
      menu.style.left = `${Math.min(e.clientX, innerWidth - menu.offsetWidth - 8)}px`
      menu.style.top = `${Math.min(e.clientY, innerHeight - menu.offsetHeight - 8)}px`
      menu.querySelector("a").focus()
    })
    for (const type of ["pointerdown", "keydown", "scroll"]) window.addEventListener(type, this.close, true)
  },
  destroyed() {
    for (const type of ["pointerdown", "keydown", "scroll"]) window.removeEventListener(type, this.close, true)
  },
}
