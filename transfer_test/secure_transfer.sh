#!/bin/bash
# 文件名: secure_transfer_final.sh
# 描述: 支持命令行参数配置的并行 rsync 数据传输与 MD5 校验脚本。
# 功能: 并行传输（rsync）、断点续传、两种 MD5 完整性校验。
#事先准备：1. 确保本地已安装 rsync 和 ssh 客户端工具。2.拥有私匙，并在config文件中配置好免密登录（需要另外配置data节点）。3.下载了md5sum工具（大部分Linux自带）。
#4.主要需要改变用户名，源目录，目标目录，md5校验模式，私匙路径。
#创建文件列表：包含远程服务器上待传输文件的绝对路径，每行一个文件路径（支持注释行和空行）。
# --- 全局变量和默认配置 ---

# 默认值
DEFAULT_USER="yutingshuai"
DEFAULT_HOST="data.hpc.sjtu.edu.cn"
DEFAULT_LOCAL_DIR="/home/nanran/Nan-Ran/transfer_test"
DEFAULT_PARALLEL_JOBS=10
DEFAULT_MODE="--full-run"

# 运行时配置
REMOTE_USER="${DEFAULT_USER}".

REMOTE_HOST="${DEFAULT_HOST}"
LOCAL_DOWNLOAD_DIR="${DEFAULT_LOCAL_DIR}"
PARALLEL_JOBS="${DEFAULT_PARALLEL_JOBS}"
MODE="${DEFAULT_MODE}"
PRIVATE_KEY="/home/nanran/.ssh/bef13101d0958aa53cdfb88102b3542c_37b9afc2c7e4bdf4520a3d278c7c1c7a_8"
LOCAL_FILE_LIST="/home/nanran/Nan-Ran/my_list.txt" # 包含绝对路径的本地文件列表（必需）

# 临时文件
FILE_LIST_TEMP="file_list_temp.txt"
LOG_FILE="transfer_errors.log"
VERIFY_ERROR_LOG="verify_errors.log"
RSYNC_OPTIONS="-aPh --progress --stats" # rsync（远程同步）选项：-a归档模式 -P显示进度 -h人性化输出

# --- 核心函数：打印帮助信息 ---

# usage（用法）：打印脚本使用说明
usage() {
    echo "使用方法: $0 [模式选项] [配置选项]"
    echo ""
    echo "模式选项:"
    echo "  --transfer-only             仅传输文件，跳过 MD5（信息摘要算法 5）校验。"
    echo "  --full-run (默认)           执行传输，并在传输完成后执行逐文件 MD5（信息摘要算法 5）校验。"
    echo "  --verify-only               跳过传输，仅对上次传输的文件列表执行 MD5（信息摘要算法 5）校验。"
    echo ""
    echo "配置选项:"
    echo "  -u, --user <username>       远程用户名 (默认: ${DEFAULT_USER})"
    echo "  -l, --login-node <hostname> 远程登录节点 (默认: ${DEFAULT_HOST})"
    echo "  -f, --file-list <path>      【必需】包含待传输文件【绝对路径】的本地文件 (例如: my_transfer_list.txt)"
    echo "  -o, --local-out-dir <path>  本地下载目录 (默认: ${DEFAULT_LOCAL_DIR})"
    echo "  -j, --jobs <num>            rsync（远程同步）并行进程数 (默认: ${DEFAULT_PARALLEL_JOBS})"
    echo "  -k, --key-path <path>       SSH（安全外壳协议）私钥文件路径 (用于免密登录，默认: 无)"
    echo "  -h, --help                  显示此帮助信息。"
    echo ""
    echo "提示: 文件列表中的路径必须是远程服务器上的【绝对路径】。"
    echo "注意: 校验时会在本地下载目录中创建完整的远程路径结构。"
    exit 0
}

# --- 核心函数：数据传输 ---

# perform_transfer（执行传输）：读取文件列表并并行执行 rsync（远程同步）
perform_transfer() {
    echo "🐾 检查并创建本地下载目录: ${LOCAL_DOWNLOAD_DIR}"
    mkdir -p "${LOCAL_DOWNLOAD_DIR}"

    # 构建 SSH（安全外壳协议）客户端身份选项
    SSH_I_OPTION=""
    # 构建 rsync（远程同步）的 -e 选项
    SSH_IDENTITY_OPTION=""
    
    if [ -n "${PRIVATE_KEY}" ]; then
        SSH_I_OPTION="-i ${PRIVATE_KEY}"
        SSH_IDENTITY_OPTION="-e 'ssh -i '"${PRIVATE_KEY}"''"
        echo "🔒 正在使用指定的私钥路径进行认证: ${PRIVATE_KEY}"
        if [ -f "${PRIVATE_KEY}" ]; then
            chmod 600 "${PRIVATE_KEY}" 2>/dev/null
        fi
    fi

    # *** 核心修改：直接使用本地列表中的【绝对路径】***
    echo "🔎 正在从本地文件列表 (${LOCAL_FILE_LIST}) 读取待传输文件..."
    
    # 清理空行和注释行
    grep -vE "^\s*#|^\s*$" "${LOCAL_FILE_LIST}" > "${FILE_LIST_TEMP}"

    if [ ! -s "${FILE_LIST_TEMP}" ]; then
        echo "❌ 错误: 文件列表 '${LOCAL_FILE_LIST}' 为空或仅包含注释。"
        rm -f "${FILE_LIST_TEMP}"
        return 1
    fi

    echo "📋 成功获取到 $(wc -l < "${FILE_LIST_TEMP}") 个文件列表。"
    echo "🚀 开始并行 ${PARALLEL_JOBS} 组 rsync（远程同步）传输..."
    
    rm -f "${LOG_FILE}"

    # 使用 xargs（命令行参数生成器）进行并行传输
    cat "${FILE_LIST_TEMP}" | xargs --max-procs="${PARALLEL_JOBS}" --replace=% \
        bash -c '
            # FILE_ITEM 是远程文件的绝对路径 (例如: /lustre/.../file.pdf)
            FILE_ITEM="$1"
            
            SOURCE="${FILE_ITEM}" 
            
            echo "⏳ 正在传输: ${FILE_ITEM}"
            
            # rsync（远程同步）命令：使用 --relative 保持完整的绝对路径结构
            rsync '"${RSYNC_OPTIONS}"' --relative \
                  '"${SSH_IDENTITY_OPTION}"' \
                  "'"${REMOTE_USER}"'@'"${REMOTE_HOST}"':${SOURCE}" "'"${LOCAL_DOWNLOAD_DIR}"'"
            
            if [ $? -ne 0 ]; then
                echo "🚨 传输失败: ${FILE_ITEM} (rsync（远程同步）退出码: $?)" >> '"${LOG_FILE}"'
                exit 1 
            else
                echo "✅ 传输完成: ${FILE_ITEM}"
                exit 0 
            fi
        ' _ %

    # 错误检查
    echo "✨ 传输完成！正在检查错误日志..."
    if [ -f "${LOG_FILE}" ] && [ -s "${LOG_FILE}" ]; then
        echo "⚠️ **注意**: 发现传输失败的记录 (${LOG_FILE})。请检查并重试！"
        cat "${LOG_FILE}"
        return 1
    else
        echo "🎉 初步检查未发现传输失败的记录！"
        return 0
    fi
}

# --- 核心函数：MD5（信息摘要算法 5）校验 ---

# perform_checksum（执行校验）：逐个校验已下载文件
perform_checksum() {
    echo "🛡️ 正在进行【MD5（信息摘要算法 5）校验】(逐个文件)..."

    # 确保文件列表存在 (由 perform_transfer 生成)
    if [ ! -s "${FILE_LIST_TEMP}" ]; then
        echo "⚠️ 文件列表 (${FILE_LIST_TEMP}) 不存在。您可能需要先运行一次传输模式。"
        return 1
    fi
    
    rm -f "${VERIFY_ERROR_LOG}"
    VERIFY_FAIL=0

    # 逐行读取【绝对路径】文件列表并校验
    while IFS= read -r REMOTE_FILE_PATH; do
        
        # 1. 远程计算 MD5（信息摘要算法 5）
        # 远程执行 md5sum（计算并检查 MD5 校验和的命令）
        REMOTE_MD5=$(ssh ${SSH_I_OPTION} "${REMOTE_USER}@${REMOTE_HOST}" "md5sum ${REMOTE_FILE_PATH} 2>/dev/null | awk '{print \$1}'")
        
        # 2. 本地计算 MD5（信息摘要算法 5）
        # 本地路径 = 本地下载目录 + 远程绝对路径（由于 rsync --relative 的行为）
        LOCAL_FILE_PATH="${LOCAL_DOWNLOAD_DIR}${REMOTE_FILE_PATH}"
        
        LOCAL_MD5=$(md5sum "${LOCAL_FILE_PATH}" 2>/dev/null | awk '{print $1}')
        
        # 3. 比较
        if [ "${REMOTE_MD5}" != "${LOCAL_MD5}" ]; then
            VERIFY_FAIL=$((VERIFY_FAIL + 1))
            echo "❌ 校验失败：${REMOTE_FILE_PATH}" | tee -a "${VERIFY_ERROR_LOG}"
            echo "   (远程: ${REMOTE_MD5}, 本地: ${LOCAL_MD5})" | tee -a "${VERIFY_ERROR_LOG}"
        else
            echo "✅ 校验通过：${REMOTE_FILE_PATH}"
        fi
    done < "${FILE_LIST_TEMP}"
    
    echo "--- 校验结果 ---"
    echo "校验失败文件数: ${VERIFY_FAIL}"
    
    if [ "${VERIFY_FAIL}" -eq 0 ]; then
        echo "💖 校验成功！所有文件 MD5（信息摘要算法 5）值完全一致，传输完整可靠！"
        return 0
    else
        echo "💥 校验失败！详细信息请查看 ${VERIFY_ERROR_LOG}"
        return 1
    fi
}

# --- 核心函数：清理 ---

# cleanup（清理）：删除临时文件
cleanup() {
    echo "🧹 正在清理临时文件..."
    rm -f "${FILE_LIST_TEMP}"
    # 不删除日志文件，方便用户查看
}

# --- 脚本主逻辑 ---

# main（主函数）
main() {
    # 命令行参数解析
    # 使用 getopts 仅支持短选项，我们使用手动解析支持长短选项
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --transfer-only) MODE="--transfer-only" ;;
            --full-run) MODE="--full-run" ;;
            --verify-only) MODE="--verify-only" ;;
            -u | --user)
                if [ "$2" ]; then REMOTE_USER="$2"; shift; fi
                ;;
            -l | --login-node)
                if [ "$2" ]; then REMOTE_HOST="$2"; shift; fi
                ;;
            -f | --file-list)
                if [ "$2" ]; then LOCAL_FILE_LIST="$2"; shift; fi
                ;;
            -o | --local-out-dir)
                if [ "$2" ]; then LOCAL_DOWNLOAD_DIR="$2"; shift; fi
                ;;
            -j | --jobs)
                if [ "$2" ]; then PARALLEL_JOBS="$2"; shift; fi
                ;;
            -k | --key-path)
                if [ "$2" ]; then PRIVATE_KEY="$2"; shift; fi
                ;;
            -h | --help)
                usage
                ;;
            *)
                echo "无效选项或参数: $1" >&2
                usage
                ;;
        esac
        shift
    done

    # 检查【必需】参数
    if [ -z "${LOCAL_FILE_LIST}" ]; then
        echo "❌ 错误: -f 或 --file-list 参数是必需的。"
        usage
    fi

    if [ ! -f "${LOCAL_FILE_LIST}" ]; then
        echo "❌ 错误: 本地文件列表 '${LOCAL_FILE_LIST}' 不存在。"
        exit 1
    fi

    # 打印当前配置
    echo "--- 当前配置 ---"
    echo "用户: ${REMOTE_USER} | 节点: ${REMOTE_HOST}"
    echo "本地文件列表: ${LOCAL_FILE_LIST}"
    echo "本地目标: ${LOCAL_DOWNLOAD_DIR}"
    echo "并行组数: ${PARALLEL_JOBS} | 运行模式: ${MODE}"
    echo "使用密钥: ${PRIVATE_KEY:-无}"
    echo "------------------"
    
    # 捕获退出信号，确保清理工作
    trap cleanup EXIT

    TRANSFER_STATUS=0
    VERIFY_STATUS=0
    
    case "${MODE}" in
        "--transfer-only")
            echo "--- 模式：仅传输 ---"
            perform_transfer
            TRANSFER_STATUS=$?
            ;;
        "--full-run")
            echo "--- 模式：完整运行 (传输 + MD5（信息摘要算法 5）校验) ---"
            perform_transfer
            TRANSFER_STATUS=$?
            if [ "${TRANSFER_STATUS}" -eq 0 ]; then
                perform_checksum
                VERIFY_STATUS=$?
            fi
            ;;
        "--verify-only")
            echo "--- 模式：仅校验 ---"
            # 仅校验模式下，需要先将用户提供的文件列表内容复制到临时文件，以便校验函数使用
            grep -vE "^\s*#|^\s*$" "${LOCAL_FILE_LIST}" > "${FILE_LIST_TEMP}"
            perform_checksum
            VERIFY_STATUS=$?
            ;;
        *)
            echo "错误: 未知的运行模式。"
            exit 1
            ;;
    esac

    # 脚本总结
    echo "✅ 脚本运行结束啦！喵~"
    if [ "${TRANSFER_STATUS}" -ne 0 ] || ([ "${MODE}" != "--transfer-only" ] && [ "${VERIFY_STATUS}" -ne 0 ]); then
        exit 1 # 如果传输或校验失败，返回非零退出码
    fi
}

# 运行主函数
main "$@"