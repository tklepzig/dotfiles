-- diffview: same key closes its own view, a different key switches straight to it.
-- The open kind is tracked here because the view object can't tell worktree from
-- staged apart — both carry rev_arg = nil. Reconciled against the live view on every
-- press, so a manual :DiffviewClose can't leave this stale.
local diffview_open_kind = nil

-- pcall: the gn/gN mappings exist before the plugin is loaded.
local function is_diffview_open()
  local ok, lib = pcall(require, "diffview.lib")
  return ok and lib.get_current_view() ~= nil
end

local function diffview_toggle(kind, command)
  local is_open = is_diffview_open()

  if is_open and diffview_open_kind == kind then
    vim.cmd("DiffviewClose")
    diffview_open_kind = nil
    return
  end

  if is_open then vim.cmd("DiffviewClose") end
  -- command may be a function so the branch probe only runs when actually opening
  vim.cmd(type(command) == "function" and command() or command)
  diffview_open_kind = kind
end

-- GitHub's "Hide whitespace changes" equivalent. Diffview's panes are plain
-- `diffthis` buffers, so this is 'diffopt' (iwhiteall = git's -w), not a plugin
-- setting -- and it applies to every diff, fugitive's included. diffupdate is
-- what makes open panes re-highlight instead of keeping the stale hunks.
local function toggle_diff_whitespace()
  local ignoring = vim.tbl_contains(vim.opt.diffopt:get(), "iwhiteall")

  if ignoring then
    vim.opt.diffopt:remove("iwhiteall")
  else
    vim.opt.diffopt:append("iwhiteall")
  end

  vim.cmd("diffupdate")
  vim.notify(ignoring and "diff: whitespace shown" or "diff: whitespace ignored")
end

local function git_base_branch()
  vim.fn.system("git rev-parse --verify --quiet refs/heads/master")
  return vim.v.shell_error == 0 and "master" or "main"
end

-- branch vs its base
local function diffview_branch_command()
  -- imply-local: right-hand side is the editable working-tree file
  return "DiffviewOpen " .. git_base_branch() .. "...HEAD --imply-local"
end

-- the branch's own commits, one at a time; --range goes to `git log`, so two dots
-- (three-dot log = symmetric difference and would pull in base-only commits)
local function diffview_commits_command()
  return "DiffviewFileHistory --range=" .. git_base_branch() .. "..HEAD"
end

-- last N commits of HEAD, base branch irrelevant; count1 is count-or-1.
-- First-parent walk, so N steps across a merge span more than `git log -N`.
local function last_commits_range()
  local count = vim.v.count1
  vim.fn.system("git rev-parse --verify --quiet HEAD~" .. count)

  if vim.v.shell_error ~= 0 then
    vim.notify("diffview: fewer than " .. count .. " commits on HEAD", vim.log.levels.WARN)
    return nil
  end

  return "HEAD~" .. count .. "..HEAD", count
end

local function git_succeeds(args)
  local output = vim.fn.systemlist(vim.list_extend({ "git" }, args))
  return vim.v.shell_error == 0, output[1]
end

-- rev through HEAD with rev itself included, so the oldest commit N<leader>gn
-- would reach can be named instead of counted
local function commits_from_range(rev)
  local found, sha = git_succeeds({ "rev-parse", "--verify", "--quiet", rev .. "^{commit}" })

  if not found then
    vim.notify("diffview: no commit " .. rev, vim.log.levels.WARN)
    return nil
  end

  if not git_succeeds({ "merge-base", "--is-ancestor", sha, "HEAD" }) then
    vim.notify("diffview: " .. rev .. " is not an ancestor of HEAD", vim.log.levels.WARN)
    return nil
  end

  if not git_succeeds({ "rev-parse", "--verify", "--quiet", sha .. "^" }) then
    vim.notify("diffview: " .. rev .. " is the root commit", vim.log.levels.WARN)
    return nil
  end

  return sha .. "^..HEAD", sha
end

return {
  -- base (shared with vim profile)
  { "tomasiser/vim-code-dark" },
  { "christoomey/vim-tmux-navigator" },
  { "mbbill/undotree" },
  { "rafi/awesome-vim-colorschemes" },

  -- general
  { "godlygeek/tabular" },
  { "fladson/vim-kitty" },
  {
    "nvim-tree/nvim-tree.lua",
    config = function()
      local is_zoomed = false

      require("nvim-tree").setup({
        disable_netrw = false,
        hijack_netrw = true,
        on_attach = function(bufnr)
          local api = require("nvim-tree.api")
          api.config.mappings.default_on_attach(bufnr)
          vim.keymap.set("n", "_", api.tree.change_root_to_node, { buffer = bufnr, noremap = true, silent = true, nowait = true, desc = "CD" })
          vim.keymap.set("n", "A", function()
            if is_zoomed then
              api.tree.resize({ width = 50 })
              is_zoomed = false
            else
              api.tree.resize({ width = vim.o.columns })
              is_zoomed = true
            end
          end, { buffer = bufnr, noremap = true, silent = true, nowait = true })
        end,
        filters = {
          git_ignored = true,
          dotfiles = false,
        },
        view = {
          width = 50,
        },
        actions = {
          open_file = {
            quit_on_open = true,
            window_picker = {
              enable = false
            },
          },
        },
        renderer = {
          group_empty = false,
          special_files = {},
          icons = {
            show = {
              file = false,
              folder = false,
              folder_arrow = true,
              git = true,
            },
            glyphs = {
              git = {
                unstaged  = "✹",
                staged    = "✚",
                untracked = "✭",
                renamed   = "➜",
                unmerged  = "═",
                deleted   = "✖",
                ignored   = "☒",
              },
            },
          },
        },
      })

      vim.api.nvim_create_autocmd("FileType", {
        pattern = "NvimTree",
        callback = function()
          vim.cmd([[
            hi! NvimTreeImageFile ctermfg=211  ctermbg=NONE guifg=#f48fb1 guibg=NONE
            hi! NvimTreeExecFile  ctermfg=NONE ctermbg=NONE guifg=NONE guibg=NONE
            syn match NvimTreeFileImg   #\zs.*\.\(svg\|png\|jpg\|jpeg\|gif\|ico\|webp\)$#
            syn match NvimTreeFileMd    #\zs.*\.mdx\?$#
            syn match NvimTreeFileYml   #\zs.*\.yml$#
            syn match NvimTreeFileJson  #\zs.*\.json$#
            syn match NvimTreeFileHtml  #\zs.*\.html$#
            syn match NvimTreeFileCss   #\zs.*\.css$#
            syn match NvimTreeFileJs    #\zs.*\.js$#
            syn match NvimTreeFileTs    #\zs.*\.tsx\?$#
            syn match NvimTreeFileConf  #\zs.*\.\(conf\|config\)$#
            hi NvimTreeFileImg  ctermfg=211    ctermbg=NONE guifg=#f48fb1 guibg=NONE
            hi NvimTreeFileMd   ctermfg=blue   ctermbg=NONE guifg=#3366FF guibg=NONE
            hi NvimTreeFileYml  ctermfg=yellow ctermbg=NONE guifg=yellow  guibg=NONE
            hi NvimTreeFileJson ctermfg=yellow ctermbg=NONE guifg=yellow  guibg=NONE
            hi NvimTreeFileHtml ctermfg=yellow ctermbg=NONE guifg=yellow  guibg=NONE
            hi NvimTreeFileCss  ctermfg=cyan   ctermbg=NONE guifg=cyan    guibg=NONE
            hi NvimTreeFileJs   ctermfg=214    ctermbg=NONE guifg=#ffa500 guibg=NONE
            hi NvimTreeFileTs   ctermfg=176    ctermbg=NONE guifg=#c586c0 guibg=NONE
            hi NvimTreeFileConf ctermfg=yellow ctermbg=NONE guifg=yellow  guibg=NONE
          ]])
        end,
      })
    end,
  },
  { "tpope/vim-fugitive" },
  { "junegunn/gv.vim" },
  { "airblade/vim-gitgutter" },
  {
    "sindrets/diffview.nvim",
    cmd = { "DiffviewOpen", "DiffviewFileHistory" },
    -- gn/gN can't live in `keys`: lazy re-feeds only the lhs, losing the typed
    -- count on the first press. `cmd` above still lazy-loads on the command.
    init = function()
      local function cumulative(range) return "DiffviewOpen " .. range end
      local function history(range) return "DiffviewFileHistory --range=" .. range end

      local function open_last_commits(kind_prefix, build_command)
        return function()
          local range, count = last_commits_range()
          if not range then return end

          -- count is part of the kind so 3<leader>gn after 1<leader>gn switches, not closes
          diffview_toggle(kind_prefix .. count, build_command(range))
        end
      end

      local function open_commits_from(kind_prefix, build_command)
        return function(command)
          local range, sha = commits_from_range(command.args)
          if not range then return end

          diffview_toggle(kind_prefix .. sha, build_command(range))
        end
      end

      vim.keymap.set(
        "n",
        "<leader>gn",
        open_last_commits("last-cumulative:", cumulative),
        { silent = true, desc = "Toggle diffview: last N commits, cumulative" }
      )

      vim.keymap.set(
        "n",
        "<leader>gN",
        open_last_commits("last-history:", history),
        { silent = true, desc = "Toggle diffview: last N commits, one at a time" }
      )

      vim.api.nvim_create_user_command(
        "DiffviewFrom",
        open_commits_from("from-cumulative:", cumulative),
        { nargs = 1, desc = "Toggle diffview: commits from {rev} to HEAD, cumulative" }
      )

      vim.api.nvim_create_user_command(
        "DiffviewFromHistory",
        open_commits_from("from-history:", history),
        { nargs = 1, desc = "Toggle diffview: commits from {rev} to HEAD, one at a time" }
      )
    end,
    keys = {
      {
        "<leader>gd",
        function() diffview_toggle("worktree", "DiffviewOpen") end,
        desc = "Toggle diffview: uncommitted changes",
      },
      {
        "<leader>gb",
        function() diffview_toggle("branch", diffview_branch_command) end,
        desc = "Toggle diffview: branch vs base",
      },
      {
        "<leader>gc",
        function() diffview_toggle("commits", diffview_commits_command) end,
        desc = "Toggle diffview: branch commits, one at a time",
      },
      {
        "<leader>gw",
        toggle_diff_whitespace,
        desc = "Toggle whitespace changes in diffs",
      },
    },
    opts = {
      -- nvim-web-devicons isn't installed; adding it would also change nvim-tree
      use_icons = false,
    },
  },
  { "scrooloose/nerdcommenter" },
  { "sheerun/vim-polyglot",           commit = "4d4aa5fe553a47ef5c5c6d0a97bb487fdfda2d5b" },
  { "tpope/vim-surround" },
  { "jiangmiao/auto-pairs" },
  { "dyng/ctrlsf.vim" },
  { "Yggdroot/indentLine" },
  { "benmills/vimux" },
  { "junegunn/fzf",                   build = function() vim.fn["fzf#install"]() end },
  { "junegunn/fzf.vim" },
  { "tklepzig/vim-buffer-navigator" },
  { "neoclide/coc.nvim",              branch = "release" },
  { "tpope/vim-abolish" },
  { "mracos/mermaid.vim" },
  { "markonm/traces.vim" },
  { "github/copilot.vim" },
  { "wellle/context.vim" },
  { "samoshkin/vim-mergetool" },
  { "rhysd/conflict-marker.vim" },
  { "HerringtonDarkholme/yats.vim" },
  { "alvan/vim-closetag" },
  { "janko/vim-test" },
  { "thinca/vim-themis" },

  -- markdown & Co
  { "junegunn/goyo.vim" },
  { "junegunn/seoul256.vim" },
  { "junegunn/limelight.vim" },
  { "plasticboy/vim-markdown" },
  { "mzlogin/vim-markdown-toc" },
  { "tklepzig/vim-markdown-navigator" },
  { "lervag/vimtex" },

  -- ruby
  { "vim-ruby/vim-ruby" },
  { "tpope/vim-rails" },
  { "tpope/vim-bundler" },
  { "tpope/vim-rake" },
  { "tpope/vim-projectionist" },
  { "tpope/vim-dadbod" },
  { "kristijanhusak/vim-dadbod-ui" },

  -- neovim-specific
  { "nvim-lua/plenary.nvim" },

  {
    "nvim-treesitter/nvim-treesitter",
    build = ":TSUpdate",
  },

  {
    "CopilotC-Nvim/CopilotChat.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    event = "VeryLazy",
    config = function()
      require("CopilotChat").setup({
        mappings = {
          complete = "<C-x>",
          reset = "<leader>cr",
          accept_diff = "<leader>ca"
        }
      })

      vim.api.nvim_create_user_command("CC", function(opts)
        vim.cmd("CopilotChat " .. opts.args)
      end, { range = true, nargs = "*" })

      vim.api.nvim_create_user_command("CT", function(opts)
        vim.cmd("CopilotTests " .. opts.args)
      end, { range = true, nargs = "*" })
    end,
  },

  {
    "ravitemer/mcphub.nvim",
    dependencies = { "nvim-lua/plenary.nvim" },
    build = "bundled_build.lua",
    config = function()
      require("mcphub").setup({
        use_bundled_binary = true,
      })
    end,
  },

  { dir = vim.fn.expand("$HOME/.dotfiles/vim/neovim/local-plugins/claude-code"), name = "claude-code" },
}
