#!/bin/bash

if ! systemctl is-active --quiet nginx; then

    systemctl start nginx
    sleep 2

    if ! systemctl is-active --quiet nginx; then
        exit 1
    fi

fi

exit 0
