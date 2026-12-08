# Start the TestiOS panel on the first console for the test user.
if [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ "$(id -un)" = "user" ]; then
    exec /usr/local/bin/testios-panel
fi
