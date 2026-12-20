// SPDX-License-Identifier: GPL-2.0
/*
 * hello_debug.c - Minimal Linux kernel module designed for hands-on
 * kernel debugging with GDB (QEMU), dynamic_debug, ftrace, and BeaglePlay.
 *
 * Features:
 *  - Creates /proc/hello_debug so user-space reads/writes trigger kernel code
 *  - Keeps an internal counter and buffer you can inspect live in GDB
 *  - Demonstrates pr_info(), pr_debug() (dynamic_debug), and module parameters
 */

#include <linux/init.h>
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/proc_fs.h>
#include <linux/uaccess.h>
#include <linux/mutex.h>

#define PROC_NAME "hello_debug"
#define BUF_SIZE  128

static char *greeting = "Hello from BeaglePlay kernel module";
module_param(greeting, charp, 0644);
MODULE_PARM_DESC(greeting, "Greeting string returned by /proc/hello_debug");

struct hello_state {
	unsigned int read_count;
	unsigned int write_count;
	char last_msg[BUF_SIZE];
	struct mutex lock;
};

static struct hello_state g_state;
static struct proc_dir_entry *g_proc_entry;

/* Good GDB breakpoint target: `b hello_proc_read` after `lx-symbols` */
static ssize_t hello_proc_read(struct file *file, char __user *ubuf,
			       size_t count, loff_t *ppos)
{
	char kbuf[256];
	int len;

	if (*ppos > 0)
		return 0;

	mutex_lock(&g_state.lock);
	g_state.read_count++;
	len = scnprintf(kbuf, sizeof(kbuf),
			"greeting: %s\nread_count: %u\nwrite_count: %u\nlast_msg: %s\n",
			greeting, g_state.read_count, g_state.write_count,
			g_state.last_msg);
	mutex_unlock(&g_state.lock);

	pr_debug("hello_debug: read #%u (%d bytes)\n", g_state.read_count, len);

	if (copy_to_user(ubuf, kbuf, len))
		return -EFAULT;

	*ppos = len;
	return len;
}

/* Good GDB breakpoint target: `b hello_proc_write` */
static ssize_t hello_proc_write(struct file *file, const char __user *ubuf,
				size_t count, loff_t *ppos)
{
	size_t to_copy = min(count, (size_t)(BUF_SIZE - 1));

	mutex_lock(&g_state.lock);
	if (copy_from_user(g_state.last_msg, ubuf, to_copy)) {
		mutex_unlock(&g_state.lock);
		return -EFAULT;
	}
	g_state.last_msg[to_copy] = '\0';
	/* Strip trailing newline if present */
	if (to_copy > 0 && g_state.last_msg[to_copy - 1] == '\n')
		g_state.last_msg[to_copy - 1] = '\0';

	g_state.write_count++;
	pr_info("hello_debug: write #%u -> '%s'\n",
		g_state.write_count, g_state.last_msg);
	mutex_unlock(&g_state.lock);

	return count;
}

static const struct proc_ops hello_proc_ops = {
	.proc_read  = hello_proc_read,
	.proc_write = hello_proc_write,
};

static int __init hello_debug_init(void)
{
	mutex_init(&g_state.lock);
	g_state.read_count = 0;
	g_state.write_count = 0;
	strscpy(g_state.last_msg, "(none yet)", sizeof(g_state.last_msg));

	g_proc_entry = proc_create(PROC_NAME, 0666, NULL, &hello_proc_ops);
	if (!g_proc_entry) {
		pr_err("hello_debug: failed to create /proc/%s\n", PROC_NAME);
		return -ENOMEM;
	}

	pr_info("hello_debug: loaded! Try `cat /proc/%s` or `echo test > /proc/%s`\n",
		PROC_NAME, PROC_NAME);
	return 0;
}

static void __exit hello_debug_exit(void)
{
	proc_remove(g_proc_entry);
	pr_info("hello_debug: unloaded (reads=%u, writes=%u)\n",
		g_state.read_count, g_state.write_count);
}

module_init(hello_debug_init);
module_exit(hello_debug_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("BeaglePlay Linux Learning Project");
MODULE_DESCRIPTION("Sample ARM64 kernel module for GDB, dynamic_debug, and ftrace");
MODULE_VERSION("1.0");
