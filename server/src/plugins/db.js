export async function registerDb(app, pools) {
    app.decorate('pools', pools);

    // pg.Pool 在空闲连接被数据库终止时会发出 error 事件；
    // 没有监听器会导致进程退出。这里记录日志并交由连接池丢弃该连接。
    for (const [name, pool] of Object.entries(pools)) {
        if (typeof pool.on === 'function') {
            pool.on('error', (error) => {
                app.log.warn({ err: error, pool: name }, 'db.pool_error');
            });
        }
    }

    app.addHook('onClose', async () => {
        await Promise.all(
            Object.values(pools).map((pool) =>
                typeof pool.end === 'function' ? pool.end() : undefined,
            ),
        );
    });
}
