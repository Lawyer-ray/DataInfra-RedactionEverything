# 本地开发入口（macOS / Linux）。实现全部落在 scripts/devctl.sh 与 scripts/doctor.sh。
# 用法：make help
SHELL := /bin/bash
.DEFAULT_GOAL := help

DEVCTL := bash scripts/devctl.sh

.PHONY: help tracy up dev up-bg down restart status logs install env doctor \
        frontend backend proto proto-shots test lint build

##@ 帮助
help: ## 列出全部目标
	@awk 'BEGIN {FS = ":.*##"; printf "\n用法: make <目标>\n"} \
	/^##@/ { printf "\n\033[1m%s\033[0m\n", substr($$0, 5) } \
	/^[a-zA-Z0-9_-]+:.*?## / { printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@printf "\n端口：3000 前端 / 8000 后端 / 8080 文本 / 8082 OCR / 8090 视觉\n"
	@printf "文档：docs/LOCAL_DEV.md\n\n"

##@ 启动与停止
tracy: ## 一条命令：补依赖 → 后台起全栈 → 等就绪 → 开浏览器
	@$(DEVCTL) tracy

up: ## 前台启动全栈（Ctrl+C 停止；macOS 自动走 dev-mac.mjs）
	@$(DEVCTL) up

dev: ## up 的别名
	@$(DEVCTL) up

up-bg: ## 后台启动全栈，日志 logs/dev-stack.log
	@$(DEVCTL) up-bg

down: ## 停止全部本地服务（幂等）
	@$(DEVCTL) down

restart: ## 先 down 再 up-bg
	@$(DEVCTL) restart

status: ## 逐端口查看 3000/8000/8080/8082/8090 占用
	@$(DEVCTL) status

logs: ## 跟踪后台日志（SERVICE=backend 只看某一服务）
	@$(DEVCTL) logs

##@ 环境准备
install: ## 安装三个 venv 与前端依赖（幂等，先打印计划）
	@$(DEVCTL) install

env: ## 缺 .env 时从 .env.mac.example 复制（不覆盖已有文件）
	@$(DEVCTL) env

doctor: ## 体检：版本、venv、.env 是否存在、端口、磁盘
	@bash scripts/doctor.sh

##@ 单独服务
frontend: ## 只启动 Vite 前端（3000）
	@$(DEVCTL) frontend

backend: ## 只启动 FastAPI 后端（8000，--reload）
	@$(DEVCTL) backend

proto: ## 启动原型静态服务（8898，已占用则提示已在运行）
	@$(DEVCTL) proto

proto-shots: ## Chrome headless 逐页截图到 frontend/prototype/_shots/
	@$(DEVCTL) proto-shots

##@ 校验与构建
test: ## 前端 vitest + 后端 pytest
	@$(DEVCTL) test

lint: ## 前端 eslint + 后端 ruff（存在时）
	@$(DEVCTL) lint

build: ## 构建前端产物
	@$(DEVCTL) build

privacy: ## 敏感信息存量审计（只报警不出错；STRICT=1 才失败）
	@python3 backend/devtools/security_guard.py --check sensitive --mode all \
		$(if $(STRICT),--strict,)

privacy-llm: ## 大模型语义复审当前暂存区（需在 .env 配 PRIVACY_LLM_*）
	@bash scripts/llm_privacy_hook.sh
