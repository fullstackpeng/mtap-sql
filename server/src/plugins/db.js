export async function registerDb(app, pools) {
    app.decorate('pools', pools);

    app.addHook('onClose', async () => {
        await Promise.all(
            Object.values(pools).map((pool) =>
                typeof pool.end === 'function' ? pool.end() : undefined,
            ),
        );
    });
}
