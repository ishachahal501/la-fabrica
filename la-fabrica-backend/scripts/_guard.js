module.exports = function assertTestDb(uri) {
  const name = (uri || '').split('?')[0].split('/').pop();
  if (!/_test$/.test(name)) {
    console.error(`Refusing to run: database name must end with _test, got: ${name || '(unset)'}`);
    process.exit(2);
  }
};
